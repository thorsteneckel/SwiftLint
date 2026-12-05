import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ArrayClearRangeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "array_clear_range",
        name: "Array Clear Range",
        description: "Use removeAll(keepingCapacity: true) when deleting a local array's entire range",
        rationale: """
            Removing or replacing every element of an array through a range keeps the allocated capacity.
            Calling removeAll(keepingCapacity: true) expresses that choice directly, for example when refilling it.
            Calling removeAll() releases spare capacity. The analyzer checks the original and suggested operations.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func trim(_ items: inout [Int]) { items.removeSubrange(1..<items.count) }",
            "func release(_ items: inout [Int]) { items.removeAll() }",
        ]),
        triggeringExamples: #examples([
            "func clear(_ items: inout [Int]) { ↓items.removeSubrange(items.indices) }",
            "func clear(_ items: inout [Int]) { ↓items[...] = [] }",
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
        let finder = ClearRangeVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(types, file: file, path: path, arguments: compilerArguments),
                  candidate.resolvesRemoval(bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.base.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severity, location: location)
        }
    }
}

private struct RangeRemoval {
    typealias Symbol = (TokenSyntax, String)

    let expression: ExprSyntax
    let base: DeclReferenceExprSyntax
    let empty: ArrayExprSyntax?
    let symbols: [Symbol]

    func matches(_ types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        guard let array = types[base], array.hasPrefix("Swift.Array<"), types[expression] == "()",
              MutableLocalBinding(base, file: file, path: path, arguments: arguments) != nil else { return false }
        if let empty {
            let expected = expression.is(InfixOperatorExprSyntax.self)
                ? "Swift.ArraySlice" + array.dropFirst("Swift.Array".count) : array
            guard types[empty] == expected else { return false }
        }
        return symbols.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }

    func resolvesRemoval(bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let replacement = base.trimmedDescription + ".removeAll(keepingCapacity: true)"
        guard end <= bytes.count,
              let call = Parser.parse(source: replacement).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = call.detached.with(\.leadingTrivia, .spaces(start))
        guard let member = proposed.calledExpression.as(MemberAccessExprSyntax.self) else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            SourceKitExpressionTypes(file: file, compilerArguments: args)[proposed] == "()" &&
                member.declName.baseName.refersToStandardLibrarySymbol(
                    named: "removeAll(keepingCapacity:)", in: file, compilerArguments: args
                )
        }
    }
}

private final class ClearRangeVisitor: SyntaxVisitor {
    var candidates = [RangeRemoval]()

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil,
              let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base?.as(DeclReferenceExprSyntax.self),
              let first = node.arguments.first, first.label == nil,
              let range = fullRange(first.expression, of: base) else { return }
        let name = member.declName.baseName
        switch (name.text, node.arguments.count) {
        case ("removeSubrange", 1):
            candidates.append(RangeRemoval(expression: ExprSyntax(node), base: base, empty: nil,
                                           symbols: [(name, "removeSubrange(_:)")] + range))
        case ("replaceSubrange", 2):
            guard let last = node.arguments.last, last.label?.text == "with",
                  let empty = last.expression.as(ArrayExprSyntax.self), empty.elements.isEmpty else { return }
            candidates.append(RangeRemoval(expression: ExprSyntax(node), base: base, empty: empty,
                                           symbols: [(name, "replaceSubrange(_:with:)")] + range))
        default: break
        }
    }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        guard !node.hasError, node.operator.is(AssignmentExprSyntax.self),
              let subscriptCall = node.leftOperand.as(SubscriptCallExprSyntax.self),
              let base = subscriptCall.calledExpression.as(DeclReferenceExprSyntax.self),
              let index = subscriptCall.arguments.onlyElement, index.label == nil,
              let empty = node.rightOperand.as(ArrayExprSyntax.self), empty.elements.isEmpty,
              let range = fullRange(index.expression, of: base) else { return }
        candidates.append(RangeRemoval(expression: ExprSyntax(node), base: base, empty: empty,
                                       symbols: [(subscriptCall.leftSquare, "subscript(_:)")] + range))
    }

    private func fullRange(_ range: ExprSyntax, of base: DeclReferenceExprSyntax) -> [RangeRemoval.Symbol]? {
        func property(_ value: ExprSyntax, named names: Set<String>) -> [RangeRemoval.Symbol]? {
            guard let member = value.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == base.baseName.text,
                  names.contains(member.declName.baseName.text) else { return nil }
            return [(member.declName.baseName, member.declName.baseName.text)]
        }
        func lowerBound(_ value: ExprSyntax) -> [RangeRemoval.Symbol]? {
            value.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" ? [] : property(value, named: ["startIndex"])
        }
        if let unbounded = range.as(DeclReferenceExprSyntax.self), unbounded.baseName.text == "..." {
            return [(unbounded.baseName, "...(_:)")]
        }
        if let partial = range.as(PrefixOperatorExprSyntax.self), partial.operator.text == "..<",
           let upper = property(partial.expression, named: ["endIndex", "count"]) {
            return [(partial.operator, "..<(_:)")] + upper
        }
        if let partial = range.as(PostfixOperatorExprSyntax.self), partial.operator.text == "...",
           let lower = lowerBound(partial.expression) {
            return [(partial.operator, "...(_:)")] + lower
        }
        if let bounded = range.as(InfixOperatorExprSyntax.self),
           let token = bounded.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "..<",
           let lower = lowerBound(bounded.leftOperand),
           let upper = property(bounded.rightOperand, named: ["endIndex", "count"]) {
            return [(token, "..<(_:_:)")] + lower + upper
        }
        return property(range, named: ["indices"])
    }
}
