import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InvalidatedArrayLoopIndexRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invalidated_array_loop_index",
        name: "Invalidated Array Loop Index",
        description: "This mutation invalidates the index used by the following subscript",
        rationale: """
            A loop over an array's indices retains its original range. Clearing the array leaves no valid subscript.
            Traversing the range in reverse starts at the last element, so removing that element also invalidates the
            first index. Use the removed value directly or read the element before removing it. This analyzer checks
            adjacent operations on plain local or inout arrays, contiguous arrays and slices of standard scalar values.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func drain(_ values: inout [Int]) {
                for index in values.indices.reversed() {
                    let removed = values.remove(at: index)
                    print(removed)
                }
            }
            """,
            "func clear(_ values: inout [Int]) { for value in values { values.removeAll(); print(value) } }",
        ]),
        triggeringExamples: #examples([
            """
            func drain(_ values: inout [Int]) {
                for index in values.indices.reversed() {
                    values.remove(at: index)
                    let removed = values[↓index]
                    print(removed)
                }
            }
            """,
            """
            func clear(_ values: inout ArraySlice<String>) {
                for index in values.indices {
                    values.removeAll()
                    _ = values[↓index]
                }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(file: file, path: path, arguments: compilerArguments, types: types)
            else { return nil }
            let position = candidate.readIndex.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [IndexUse]()

        override func visitPost(_ loop: ForStmtSyntax) {
            if let use = IndexUse(loop) {
                candidates.append(use)
            }
        }
    }
}

private struct IndexUse {
    let source: DeclReferenceExprSyntax
    let write: DeclReferenceExprSyntax
    let read: DeclReferenceExprSyntax
    let index: TokenSyntax
    let readIndex: TokenSyntax
    let mutationIndex: TokenSyntax?
    let symbols: [(TokenSyntax, String)]

    init?(_ loop: ForStmtSyntax) {
        guard loop.whereClause == nil, loop.caseKeyword == nil, loop.awaitKeyword == nil,
              let name = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let indices = IndexRange(loop.sequence), let first = loop.body.statements.first,
              !first.item.is(ReturnStmtSyntax.self),
              let next = loop.body.statements.dropFirst().first,
              let call = first.eagerValue?.as(FunctionCallExprSyntax.self),
              let mutation = Removal(call, reversed: indices.reversal != nil),
              let access = next.eagerValue?.as(SubscriptCallExprSyntax.self),
              let read = access.calledExpression.as(DeclReferenceExprSyntax.self),
              let argument = access.arguments.onlyElement, argument.label == nil,
              let use = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              use.text == name.text, mutation.index == nil || mutation.index?.text == name.text,
              read.baseName.text == indices.source.baseName.text, mutation.base.baseName.text == read.baseName.text
        else { return nil }
        source = indices.source
        self.read = read
        write = mutation.base
        index = name
        readIndex = use
        mutationIndex = mutation.index
        symbols = [(indices.indices, "indices"), (mutation.member, mutation.name), (access.leftSquare, "subscript(_:)")]
            + (indices.reversal.map { [($0, "reversed()")] } ?? [])
    }

    func matches(file: SwiftLintFile, path: URL, arguments: [String], types: SourceKitExpressionTypes) -> Bool {
        let loopIndex = index.positionAfterSkippingLeadingTrivia
        guard let type = types[source], Self.isScalarArray(type),
              let value = MutableLocalBinding(source, file: file, path: path, arguments: arguments),
              write.baseName.localDefinition(in: path, arguments: arguments) == value.position,
              read.baseName.localDefinition(in: path, arguments: arguments) == value.position,
              readIndex.localDefinition(in: path, arguments: arguments) == loopIndex,
              mutationIndex.map({ $0.localDefinition(in: path, arguments: arguments) == loopIndex }) != false
        else { return false }
        return symbols.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }

    private static func isScalarArray(_ type: String) -> Bool {
        guard let split = type.firstIndex(of: "<"), type.last == ">",
              ["Swift.Array", "Swift.ArraySlice", "Swift.ContiguousArray"].contains(String(type[..<split]))
        else { return false }
        let element = type[type.index(after: split)..<type.index(before: type.endIndex)]
        // A user-defined element can run arbitrary code in deinit when the collection releases it.
        let scalars = [
            "Bool",
            "Int",
            "Int8",
            "Int16",
            "Int32",
            "Int64",
            "UInt",
            "UInt8",
            "UInt16",
            "UInt32",
            "UInt64",
            "Float",
            "Double",
            "Character",
            "String",
        ]
        return scalars.contains { element == "Swift." + $0 }
    }
}

private struct IndexRange {
    let source: DeclReferenceExprSyntax
    let indices: TokenSyntax
    let reversal: TokenSyntax?

    init?(_ expression: ExprSyntax) {
        let range: ExprSyntax
        if let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty, call.trailingClosure == nil,
           let member = call.calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "reversed", let base = member.base {
            range = base
            reversal = member.declName.baseName
        } else {
            range = expression
            reversal = nil
        }
        guard let member = range.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "indices",
              let identifier = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        source = identifier
        indices = member.declName.baseName
    }
}

private struct Removal {
    let base: DeclReferenceExprSyntax
    let member: TokenSyntax
    let name: String
    var index: TokenSyntax?

    init?(_ call: FunctionCallExprSyntax, reversed: Bool) {
        guard call.trailingClosure == nil, let operation = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = operation.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        self.base = base
        member = operation.declName.baseName
        switch member.text {
        case "removeAll":
            if let arg = call.arguments.onlyElement {
                guard arg.label?.text == "keepingCapacity", arg.expression.is(BooleanLiteralExprSyntax.self)
                else { return nil }
            } else if call.arguments.isNotEmpty {
                return nil
            }
            name = "removeAll(keepingCapacity:)"
        case "removeLast", "popLast":
            guard reversed, call.arguments.isEmpty else { return nil }
            name = member.text + "()"
        case "remove":
            guard reversed, let arg = call.arguments.onlyElement, arg.label?.text == "at",
                  let identifier = arg.expression.as(DeclReferenceExprSyntax.self) else { return nil }
            index = identifier.baseName
            name = "remove(at:)"
        default:
            return nil
        }
    }
}

private extension CodeBlockItemSyntax {
    var eagerValue: ExprSyntax? {
        if let discarded = item.as(InfixOperatorExprSyntax.self),
           discarded.leftOperand.is(DiscardAssignmentExprSyntax.self),
           discarded.operator.is(AssignmentExprSyntax.self) {
            return discarded.rightOperand
        }
        if let variable = item.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
           variable.modifiers.isEmpty, let binding = variable.bindings.onlyElement, binding.accessorBlock == nil {
            return binding.initializer?.value
        }
        return item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self)
    }
}

private extension TokenSyntax {
    func localDefinition(in path: URL, arguments: [String]) -> AbsolutePosition? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              info["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              path.matchesSourceKitFilePath(info["key.filepath"] as? String), let offset = info["key.offset"] as? Int64
        else { return nil }
        return AbsolutePosition(utf8Offset: Int(offset))
    }
}
