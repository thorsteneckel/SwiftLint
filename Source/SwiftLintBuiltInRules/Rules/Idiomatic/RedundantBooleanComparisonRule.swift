import SwiftLintCore
import SwiftSyntax

struct RedundantBooleanComparisonRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_boolean_comparison",
        name: "Redundant Boolean Comparison",
        description: "Avoid comparing a Boolean value with a Boolean literal",
        rationale: """
            A nonoptional `Bool` already represents the result of a condition. For example, `ready == true`
            has the same value as `ready`. An optional Boolean has a third state: `ready == false` and
            `ready != true` differ for `nil`. The analyzer checks the operands and the selected comparison
            operator so a custom type or overload can retain its comparison semantics.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func ready(_ flag: Bool?) -> Bool { flag == false }",
            "func equal(_ first: Bool, _ second: Bool) -> Bool { first == second }",
            "func ready(_ flag: Bool) -> Bool { !flag }",
        ]),
        triggeringExamples: #examples([
            "func ready(_ flag: Bool) -> Bool { flag ↓== true }",
            "func ready(_ flag: Bool) -> Bool { false ↓!= flag }",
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
            guard types[comparison.value] == "Swift.Bool", types[comparison.literal] == "Swift.Bool",
                  token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path,
                                                      compilerArguments: compilerArguments) else { return nil }
            let resultIsValue = (token.text == "==") == (comparison.literal.literal.tokenKind == .keyword(.true))
            let reason = resultIsValue ? "Use the Boolean value directly" : "Test the negated Boolean value"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private extension RedundantBooleanComparisonRule {
    struct Comparison {
        let token: TokenSyntax
        let value: ExprSyntax
        let literal: BooleanLiteralExprSyntax
    }

    final class Visitor: SyntaxVisitor {
        var comparisons = [Comparison]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  token.text == "==" || token.text == "!=" else { return }
            if let literal = node.rightOperand.as(BooleanLiteralExprSyntax.self),
               !node.leftOperand.is(BooleanLiteralExprSyntax.self) {
                comparisons.append(Comparison(token: token, value: node.leftOperand, literal: literal))
            } else if let literal = node.leftOperand.as(BooleanLiteralExprSyntax.self),
                      !node.rightOperand.is(BooleanLiteralExprSyntax.self) {
                comparisons.append(Comparison(token: token, value: node.rightOperand, literal: literal))
            }
        }
    }
}
