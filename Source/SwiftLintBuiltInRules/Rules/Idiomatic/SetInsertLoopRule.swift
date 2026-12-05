import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct SetInsertLoopRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "set_insert_loop",
        name: "Set Insert Loop",
        description: "Use formUnion when a loop only inserts every incoming element into the same set",
        rationale: """
            The standard Sequence overload of Set.formUnion inserts each incoming element. A single call
            expresses that operation directly. The analyzer verifies the set, loop binding, input and both
            methods, and excludes observed receivers, custom iterators, predicates and used insertion results.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func add(_ ids: inout Set<Int>, src: [Int]) { for x in src where x > 0 { ids.insert(x) } }",
            "func add(_ ids: inout Set<Int>, src: [Int]) { for x in src { print(ids.insert(x).inserted) } }",
        ]),
        triggeringExamples: #examples([
            "func add(_ ids: inout Set<Int>, src: [Int]) { ↓for x in src { ids.insert(x) } }",
            "func add(_ ids: inout Set<Int>) { ↓for x in [1, 2] { _ = ids.insert(x) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let finder = InsertLoopVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard let source = candidate.sourceType(types, file: file, path: path, arguments: compilerArguments),
                  candidate.resolvesUnion(sourceType: source, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.loop.forKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Replace the insertion loop with `\(candidate.proposal)`")
        }
    }
}

private struct SetInsertLoop {
    let loop: ForStmtSyntax
    let receiver: DeclReferenceExprSyntax
    let item: DeclReferenceExprSyntax
    let declaration: TokenSyntax
    let operation: TokenSyntax

    var proposal: String {
        receiver.trimmedDescription + ".formUnion(" + loop.sequence.trimmedDescription + ")"
    }

    func sourceType(
        _ types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]
    ) -> String? {
        guard let element = types[item], StandardScalarTypes.names.contains(element),
              types[receiver] == "Swift.Set<\(element)>", let source = types[loop.sequence],
              ["Array", "ContiguousArray", "ArraySlice", "Set", "Range", "ClosedRange"].contains(where: {
                  source == "Swift.\($0)<\(element)>"
              }), MutableLocalBinding(receiver, file: file, path: path, arguments: arguments) != nil,
              operation.refersToStandardLibrarySymbol(named: "insert(_:)", in: path, compilerArguments: arguments)
        else { return nil }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(item.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              info["key.offset"] as? Int64 == Int64(declaration.positionAfterSkippingLeadingTrivia.utf8Offset),
              isPlainSource(file: file, path: path, arguments: arguments) else { return nil }
        return source
    }

    private func isPlainSource(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        let source = loop.sequence
        if let reference = source.as(DeclReferenceExprSyntax.self) {
            let quotes = CharacterSet(charactersIn: "`")
            let target = receiver.baseName.text.trimmingCharacters(in: quotes)
            guard reference.baseName.text.trimmingCharacters(in: quotes) != target else { return false }
            return reference.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments) ||
                MutableLocalBinding(reference, file: file, path: path, arguments: arguments) != nil
        }
        if let array = source.as(ArrayExprSyntax.self), !array.elements.isEmpty {
            return array.elements.allSatisfy { field in
                let expr = field.expression
                if let name = expr.as(DeclReferenceExprSyntax.self)?.baseName {
                    return name.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
                }
                if let literal = expr.as(StringLiteralExprSyntax.self) {
                    return literal.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
                }
                return expr.is(IntegerLiteralExprSyntax.self) || expr.is(FloatLiteralExprSyntax.self) ||
                    expr.is(BooleanLiteralExprSyntax.self)
            }
        }
        guard let range = source.as(InfixOperatorExprSyntax.self),
              let token = range.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["..<", "..."].contains(token.text), range.leftOperand.is(IntegerLiteralExprSyntax.self),
              range.rightOperand.is(IntegerLiteralExprSyntax.self) else { return false }
        return token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path, compilerArguments: arguments)
    }

    func resolvesUnion(sourceType: String, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = loop.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = loop.endPositionBeforeTrailingTrivia.utf8Offset
        let text = proposal
        guard end <= bytes.count,
              let call = Parser.parse(source: text).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = call.detached.with(\.leadingTrivia, .spaces(start))
        guard let method = proposed.calledExpression.as(MemberAccessExprSyntax.self),
              let sequence = proposed.arguments.onlyElement?.expression else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: args)
            guard revised[proposed] == "()", revised[sequence] == sourceType else { return false }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: file.filepath, offset: ByteCount(method.declName.positionAfterSkippingLeadingTrivia),
                arguments: args
            )
            guard let selected = try? request.sendIfNotDisabled() else { return false }
            // The generic standard-library overload loops over its input and calls insert for each element.
            return selected["key.is_system"]?.isEqualTo(true) == true &&
                selected["key.usr"] as? String == "s:Sh9formUnionyyqd__n7ElementQyd__RszSTRd__lF"
        }
    }
}

private final class InsertLoopVisitor: SyntaxVisitor {
    var candidates = [SetInsertLoop]()

    override func visitPost(_ node: ForStmtSyntax) {
        guard !node.hasError, node.tryKeyword == nil, node.awaitKeyword == nil, node.caseKeyword == nil,
              node.whereClause == nil, node.typeAnnotation == nil,
              let variable = node.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let statement = node.body.statements.onlyElement?.item.as(ExprSyntax.self) else { return }
        let call: FunctionCallExprSyntax?
        if let assignment = statement.as(InfixOperatorExprSyntax.self),
           assignment.operator.is(AssignmentExprSyntax.self),
           assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
            call = assignment.rightOperand.as(FunctionCallExprSyntax.self)
        } else {
            call = statement.as(FunctionCallExprSyntax.self)
        }
        guard let call, call.trailingClosure == nil, let argument = call.arguments.onlyElement, argument.label == nil,
              let item = argument.expression.as(DeclReferenceExprSyntax.self), item.baseName.text == variable.text,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "insert",
              let receiver = member.base?.as(DeclReferenceExprSyntax.self) else { return }
        candidates.append(SetInsertLoop(loop: node, receiver: receiver, item: item, declaration: variable,
                                        operation: member.declName.baseName))
    }
}
