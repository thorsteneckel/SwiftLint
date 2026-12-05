import SwiftLintCore
import SwiftSyntax

struct NegativeZeroComparisonRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "negative_zero_comparison",
        name: "Negative Zero Comparison",
        description: "Avoid using a comparison with negative zero to distinguish its sign",
        rationale: """
            Positive and negative floating-point zero compare equal. For a plain zero test use `value.isZero`;
            when the sign matters, test `value.isZero && value.sign == .minus`. Ordered comparisons also treat
            both zeros alike. An explicit bit-pattern comparison can be appropriate for tests of a representation.

            The analyzer checks ordinary comparisons on standard binary floating-point types and CGFloat.
            It distinguishes a negative floating-point literal from an integer literal or a nonzero literal
            that could underflow. It does not change the expression.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func zero(_ x: Double) -> Bool { x == 0.0 }",
            "func minusZero(_ x: Float) -> Bool { x.isZero && x.sign == .minus }",
            "func negative(_ x: Double) -> Bool { x < -0.25 }",
            "func zero(_ x: Int) -> Bool { x == -0 }",
        ]),
        triggeringExamples: #examples([
            "func zero(_ x: Double) -> Bool { x == ↓-0.0 }",
            "func sign(_ x: Float) -> Bool { ↓-0x0p+2 <= x }",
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
        guard !visitor.comparisons.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.comparisons.compactMap { comparison in
            let token = comparison.token
            guard let type = types[comparison.expression.leftOperand],
                  type == types[comparison.expression.rightOperand], Self.floatTypes.contains(type),
                  token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path,
                                                      compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: comparison.zero))
        }
    }

    private static let floatTypes: Set<String> = [
        "Swift.Float16",
        "Swift.Float",
        "Swift.Double",
        "Swift.Float80",
        "CoreFoundation.CGFloat",
        "Foundation.CGFloat",
    ]
}

private extension NegativeZeroComparisonRule {
    struct Comparison {
        let expression: InfixOperatorExprSyntax
        let token: TokenSyntax
        let zero: AbsolutePosition
    }

    final class Visitor: SyntaxVisitor {
        var comparisons = [Comparison]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard !node.hasError, let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!=", "<", "<=", ">", ">="].contains(token.text),
                  let zero = negativeZero(in: node.leftOperand) ?? negativeZero(in: node.rightOperand) else { return }
            comparisons.append(Comparison(expression: node, token: token, zero: zero))
        }

        private func negativeZero(in expression: ExprSyntax) -> AbsolutePosition? {
            if let tuple = expression.as(TupleExprSyntax.self), let item = tuple.elements.onlyElement,
               item.label == nil, item.trailingComma == nil {
                return negativeZero(in: item.expression)
            }
            guard let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-",
                  let number = prefix.expression.as(FloatLiteralExprSyntax.self),
                  prefix.operator.endPositionBeforeTrailingTrivia == number.positionAfterSkippingLeadingTrivia
            else { return nil }
            let digits = number.literal.text.lowercased().filter { $0 != "_" }
            let hexadecimal = digits.hasPrefix("0x")
            let significand = digits.dropFirst(hexadecimal ? 2 : 0).prefix { $0 != (hexadecimal ? "p" : "e") }
            guard significand.contains("0"), significand.allSatisfy({ $0 == "0" || $0 == "." }) else { return nil }
            return prefix.positionAfterSkippingLeadingTrivia
        }
    }
}
