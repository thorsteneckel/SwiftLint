import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ArrayTailAccessRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "array_tail_access",
        name: "Array Tail Access",
        description: "Use last or suffix(_:) when an array end access has the same empty-input and index behavior",
        rationale: """
            A checked last-element subscript can use last. A range that clamps its lower bound to the start of the
            collection can use suffix(_:). A bare subscript traps on empty input, and a slice can have a nonzero
            start index. The analyzer verifies the standard-library operations and the replacement's return type.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func end(_ xs: [Int]) -> Int { xs[xs.count - 1] }",
            "func end(_ xs: [Int]) -> ArraySlice<Int> { xs[(xs.count - 3)...] }",
        ]),
        triggeringExamples: #examples([
            "func end(_ xs: [Int]) -> Int? { ↓xs.isEmpty ? nil : xs[xs.count - 1] }",
            "func end(_ xs: [Int]) -> ArraySlice<Int> { ↓xs[max(0, xs.count - 3)...] }",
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
        let finder = TailVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(types: types, file: file, path: path, args: compilerArguments),
                  candidate.preservesType(types: types, bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Use " + candidate.replacement)
        }
    }
}

private struct TailCandidate {
    let expression: ExprSyntax
    let base: DeclReferenceExprSyntax
    var required = [(TokenSyntax, String)]()
    var needsZeroStart = false
    var suffixCount: String?
    var replacement: String { base.trimmedDescription + (suffixCount.map { ".suffix(\($0))" } ?? ".last") }

    func matches(types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, args: [String]) -> Bool {
        guard let type = types[base],
              type.hasPrefix("Swift.Array<") || type.hasPrefix("Swift.ContiguousArray<") ||
              (!needsZeroStart && type.hasPrefix("Swift.ArraySlice<")),
              base.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: args)
        else { return false }
        return required.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: args)
        }
    }

    func preservesType(types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, args: [String]) -> Bool {
        guard let original = types[expression],
              let parsed = Parser.parse(source: replacement).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let proposed = parsed.detached.with(\.leadingTrivia, .spaces(start))
        let member = proposed.as(MemberAccessExprSyntax.self) ??
            proposed.as(FunctionCallExprSyntax.self)?.calledExpression.as(MemberAccessExprSyntax.self)
        guard let token = member?.declName.baseName, end <= bytes.count else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, arguments in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: arguments)
            return revised[proposed] == original && token.refersToStandardLibrarySymbol(
                named: suffixCount == nil ? "last" : "suffix(_:)", in: file, compilerArguments: arguments
            )
        }
    }

    mutating func property(_ value: ExprSyntax, named choices: String...) -> String? {
        guard let member = value.as(MemberAccessExprSyntax.self), sameBase(member.base) else { return nil }
        let token = member.declName.baseName
        guard choices.contains(token.text) else { return nil }
        required.append((token, token.text))
        return token.text
    }

    func sameBase(_ other: ExprSyntax?) -> Bool {
        other?.as(DeclReferenceExprSyntax.self)?.baseName.text == base.baseName.text
    }

    mutating func lastIndex(_ expression: ExprSyntax) -> Bool {
        if let offset = subtractFromEnd(expression) {
            return offset == "1"
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
              argument.label?.text == "before", let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "index", sameBase(member.base),
              property(argument.expression, named: "endIndex") != nil else { return false }
        required.append((member.declName.baseName, "index(before:)"))
        return true
    }

    mutating func clampedLowerBound(_ expression: ExprSyntax) -> Bool {
        guard let call = expression.asFunctionCall, call.arguments.count == 2,
              call.arguments.allSatisfy({ $0.label == nil }), let first = call.arguments.first?.expression,
              let second = call.arguments.last?.expression, let token = maxFunction(call.calledExpression)
        else { return false }
        required.append((token, "max(_:_:)"))
        for (lowerBound, difference) in [(first, second), (second, first)] {
            if lowerBound.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" {
                needsZeroStart = true
            } else if property(lowerBound, named: "startIndex") == nil {
                continue
            }
            if let count = subtractFromEnd(difference) {
                suffixCount = count
                return true
            }
        }
        return false
    }

    private func maxFunction(_ expression: ExprSyntax) -> TokenSyntax? {
        if let name = expression.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "max" {
            return name
        }
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "max",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
        return member.declName.baseName
    }

    private mutating func subtractFromEnd(_ expression: ExprSyntax) -> String? {
        guard let subtraction = expression.as(InfixOperatorExprSyntax.self),
              let token = subtraction.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "-",
              let count = nonnegativeCount(subtraction.rightOperand),
              let bound = property(subtraction.leftOperand, named: "endIndex", "count") else { return nil }
        if bound == "count" {
            needsZeroStart = true
        }
        required.append((token, "-(_:_:)"))
        return count
    }

    private mutating func nonnegativeCount(_ expression: ExprSyntax) -> String? {
        if let number = expression.as(IntegerLiteralExprSyntax.self)?.literal.text,
           Int(number.replacingOccurrences(of: "_", with: "")) != nil {
            return number
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), let token = maxFunction(call.calledExpression),
              call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
              let first = call.arguments.first?.expression, let last = call.arguments.last?.expression,
              (first.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" && last.is(DeclReferenceExprSyntax.self)) ||
              (last.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" && first.is(DeclReferenceExprSyntax.self))
        else { return nil }
        required.append((token, "max(_:_:)"))
        return expression.trimmedDescription
    }
}

private final class TailVisitor: SyntaxVisitor {
    var candidates = [TailCandidate]()

    override func visitPost(_ node: TernaryExprSyntax) {
        let condition: ExprSyntax
        let value: ExprSyntax
        var symbols = [(TokenSyntax, String)]()
        if node.thenExpression.is(NilLiteralExprSyntax.self) {
            condition = node.condition
            value = node.elseExpression
        } else if node.elseExpression.is(NilLiteralExprSyntax.self),
                  let negation = node.condition.as(PrefixOperatorExprSyntax.self), negation.operator.text == "!" {
            condition = negation.expression
            value = node.thenExpression
            symbols.append((negation.operator, "!(_:)"))
        } else {
            return
        }
        guard let access = value.as(SubscriptCallExprSyntax.self),
              let base = access.calledExpression.as(DeclReferenceExprSyntax.self),
              let index = access.arguments.onlyElement, index.label == nil else { return }
        symbols.append((access.leftSquare, "subscript(_:)"))
        var candidate = TailCandidate(expression: ExprSyntax(node), base: base, required: symbols)
        guard candidate.property(condition, named: "isEmpty") != nil, candidate.lastIndex(index.expression)
        else { return }
        candidates.append(candidate)
    }

    override func visitPost(_ node: SubscriptCallExprSyntax) {
        guard let base = node.calledExpression.as(DeclReferenceExprSyntax.self),
              let argument = node.arguments.onlyElement, argument.label == nil else { return }
        var candidate = TailCandidate(expression: ExprSyntax(node), base: base,
                                      required: [(node.leftSquare, "subscript(_:)")])
        let lower: ExprSyntax
        if let range = argument.expression.as(PostfixOperatorExprSyntax.self), range.operator.text == "..." {
            candidate.required.append((range.operator, "...(_:)"))
            lower = range.expression
        } else if let range = argument.expression.as(InfixOperatorExprSyntax.self),
                  let token = range.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "..<",
                  candidate.property(range.rightOperand, named: "endIndex", "count") != nil {
            if range.rightOperand.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "count" {
                candidate.needsZeroStart = true
            }
            candidate.required.append((token, "..<(_:_:)"))
            lower = range.leftOperand
        } else {
            return
        }
        guard candidate.clampedLowerBound(lower) else { return }
        candidates.append(candidate)
    }
}
