import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ArrayFirstAccessRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "array_first_access",
        name: "Array First Access",
        description: "Use first for an array access that returns nil when the collection is empty",
        rationale: """
            A checked access at startIndex can use first, as can a checked zero index on an Array or ContiguousArray.
            A slice can start at any index. A bare subscript traps on empty input, and optional elements can make
            the distinction between an empty collection and a first element of nil observable.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func head(_ values: [Int]) -> Int { values[0] }",
            "func head(_ values: ArraySlice<Int>) -> Int? { values.isEmpty ? nil : values[0] }",
        ]),
        triggeringExamples: #examples([
            "func head(_ values: [Int]) -> Int? { ↓values.isEmpty ? nil : values[0] }",
            "func head(_ values: [Int?]) -> Int?? { ↓guard !values.isEmpty else { return nil }; return values[0] }",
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
        let finder = FirstVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(types: types, file: file, path: path, arguments: compilerArguments),
                  let result = types[candidate.emptyResult],
                  candidate.resolvesFirst(bytes: bytes, result: result, path: path, arguments: compilerArguments)
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.start))
        }
    }
}

private struct ArrayFirstCandidate {
    let base: DeclReferenceExprSyntax
    let emptyResult: ExprSyntax
    let index: ExprSyntax
    let start: AbsolutePosition
    let end: AbsolutePosition
    let returns: Bool
    let required: [(TokenSyntax, String)]

    func matches(types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        guard let type = types[base], types[index] == "Swift.Int",
              type.hasPrefix("Swift.Array<") || type.hasPrefix("Swift.ContiguousArray<") ||
              (index.is(MemberAccessExprSyntax.self) && type.hasPrefix("Swift.ArraySlice<")),
              base.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
        else { return false }
        return required.allSatisfy { token, symbol in
            token.refersToStandardLibrarySymbol(named: symbol, in: path, compilerArguments: arguments)
        }
    }

    func resolvesFirst(bytes: [UInt8], result: String, path: URL, arguments: [String]) -> Bool {
        let prefix = returns ? "return " : ""
        let first = base.trimmedDescription + ".first"
        guard end.utf8Offset <= bytes.count,
              let property = Parser.parse(source: first).statements.onlyElement?.item.as(MemberAccessExprSyntax.self)
        else { return false }
        let proposed = property.detached.with(\.leadingTrivia, .spaces(start.utf8Offset + prefix.utf8.count))
        var preview = bytes
        preview.replaceSubrange(start.utf8Offset..<end.utf8Offset, with: (prefix + first).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: args)
            return revised[proposed] == result && proposed.declName.baseName.refersToStandardLibrarySymbol(
                named: "first", in: file, compilerArguments: args
            )
        }
    }
}

private final class FirstVisitor: SyntaxVisitor {
    var candidates = [ArrayFirstCandidate]()

    override func visitPost(_ node: TernaryExprSyntax) {
        guard !node.hasError else { return }
        record(node.condition, branches: (node.thenExpression, node.elseExpression),
               from: node, through: node, returns: false)
    }

    override func visitPost(_ node: IfExprSyntax) {
        guard !node.hasError, let condition = node.conditions.onlyElement?.condition.as(ExprSyntax.self),
              let other = node.elseBody?.as(CodeBlockSyntax.self),
              let success = node.body.statements.onlyElement?.item, let failure = other.statements.onlyElement?.item
        else { return }
        if let success = success.as(ReturnStmtSyntax.self)?.expression,
           let failure = failure.as(ReturnStmtSyntax.self)?.expression {
            record(condition, branches: (success, failure), from: node, through: node, returns: true)
        } else if let success = success.as(ExprSyntax.self), let failure = failure.as(ExprSyntax.self) {
            record(condition, branches: (success, failure), from: node, through: node, returns: false)
        }
    }

    override func visitPost(_ list: CodeBlockItemListSyntax) {
        for (item, following) in zip(list, list.dropFirst()) {
            guard let next = following.item.as(ReturnStmtSyntax.self), let nextValue = next.expression else { continue }
            if let stmt = item.item.as(GuardStmtSyntax.self), !stmt.hasError,
               let condition = stmt.conditions.onlyElement?.condition.as(ExprSyntax.self),
               let failure = stmt.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression {
                record(condition, branches: (nextValue, failure), from: stmt, through: next, returns: true)
            } else if let stmt = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
                      !stmt.hasError, stmt.elseBody == nil,
                      let condition = stmt.conditions.onlyElement?.condition.as(ExprSyntax.self),
                      let success = stmt.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression {
                record(condition, branches: (success, nextValue), from: stmt, through: next, returns: true)
            }
        }
    }

    private func record(
        _ condition: ExprSyntax,
        branches: (whenTrue: ExprSyntax, whenFalse: ExprSyntax),
        from start: some SyntaxProtocol,
        through end: some SyntaxProtocol,
        returns: Bool
    ) {
        let negation = condition.as(PrefixOperatorExprSyntax.self)
        let checked = negation?.expression ?? condition
        let empty = negation == nil ? branches.whenTrue : branches.whenFalse
        let value = negation == nil ? branches.whenFalse : branches.whenTrue
        guard empty.is(NilLiteralExprSyntax.self), let access = value.as(SubscriptCallExprSyntax.self),
              let base = access.calledExpression.as(DeclReferenceExprSyntax.self),
              let arg = access.arguments.onlyElement,
              arg.label == nil, let test = checked.as(MemberAccessExprSyntax.self),
              test.declName.baseName.text == "isEmpty",
              test.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == base.baseName.text else { return }
        var required = [(test.declName.baseName, "isEmpty"), (access.leftSquare, "subscript(_:)")]
        if let negation {
            guard negation.operator.text == "!" else { return }
            required.append((negation.operator, "!(_:)"))
        }
        let index = arg.expression
        if let member = index.as(MemberAccessExprSyntax.self) {
            guard member.declName.baseName.text == "startIndex",
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == base.baseName.text else { return }
            required.append((member.declName.baseName, "startIndex"))
        } else if index.as(IntegerLiteralExprSyntax.self)?.literal.text != "0" {
            return
        }
        candidates.append(ArrayFirstCandidate(base: base, emptyResult: empty, index: index,
                                              start: start.positionAfterSkippingLeadingTrivia,
                                              end: end.endPositionBeforeTrailingTrivia,
                                              returns: returns, required: required))
    }
}
