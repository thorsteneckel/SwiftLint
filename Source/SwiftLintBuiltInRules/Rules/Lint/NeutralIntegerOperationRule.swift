import SwiftLintCore
import SwiftSyntax

struct NeutralIntegerOperationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "neutral_integer_operation",
        name: "Neutral Integer Operation",
        description: "Remove the neutral arithmetic operation and keep evaluating the other operand",
        rationale: """
            Adding or subtracting zero and multiplying or dividing by one preserve an integer's value.
            The same identities apply to wrapping addition, subtraction and multiplication. Keep the
            original operand, including any calls or side effects. Enable this rule to review redundant
            arithmetic on concrete standard integers. Generic numbers and domain-specific operators
            can give these expressions a different meaning.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func adjust(_ n: Int) -> Int { 0 - n }",
            "func multiply(_ n: Float) -> Float { n * 1 }",
            "func add<T: Numeric>(_ n: T) -> T { n + 0 }",
            "func bump(_ n: UInt) -> UInt { n &+ 1 }",
        ]),
        triggeringExamples: #examples([
            "func advance(_ n: Int) -> Int { n ↓+ 0 }",
            "func unchanged(_ n: UInt8) -> UInt8 { 0x01 ↓&* n }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { expression, token in
            guard let type = types[expression.leftOperand], type == types[expression.rightOperand],
                  Self.integerTypes.contains(type),
                  token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path,
                                                      compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }

    private static let integerTypes: Set<String> = [
        "Swift.Int",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
    ]
}

private extension NeutralIntegerOperationRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [(InfixOperatorExprSyntax, TokenSyntax)]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard !node.hasError, let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return }
            let neutral: UInt8
            switch token.text {
            case "+", "&+", "-", "&-": neutral = 0
            case "*", "&*", "/": neutral = 1
            default: return
            }
            if literalValue(node.rightOperand) == neutral ||
                (["+", "&+", "*", "&*"].contains(token.text) && literalValue(node.leftOperand) == neutral) {
                candidates.append((node, token))
            }
        }

        private func literalValue(_ expression: ExprSyntax) -> UInt8? {
            guard let literal = expression.as(IntegerLiteralExprSyntax.self) else { return nil }
            let digits = literal.literal.text.lowercased().filter { $0 != "_" }
            for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where digits.hasPrefix(prefix) {
                return UInt8(digits.dropFirst(2), radix: radix)
            }
            return UInt8(digits)
        }
    }
}
