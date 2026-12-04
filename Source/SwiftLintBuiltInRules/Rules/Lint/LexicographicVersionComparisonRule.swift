import Foundation
import SwiftLintCore
import SwiftSyntax

struct LexicographicVersionComparisonRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "lexicographic_version_comparison",
        name: "Lexicographic Version Comparison",
        description: "Compare structured versions using their numeric or semantic ordering",
        rationale: """
            As strings, "9.10" sorts after "10.0". A release version from a bundle, a device's system version,
            or a SwiftPM Version converted to its description can therefore give an incorrect result with
            `<`, `<=`, `>`, and `>=`. Use `#available` for operating-system APIs. For package requirements,
            compare the Version values themselves so that prerelease ordering is preserved.

            The rule follows immutable aliases and requires a version API on at least one side. Ordinary model
            names, build identifiers, arbitrary strings and equality checks can have their own semantics.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let isEarlier = \"9.10\" < \"10.0\"",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as! String
            let early = version ↓< "10.0.0"
            """,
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = VersionStringOrigins(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.comparisons.compactMap { comparison in
            guard let operation = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  let lhs = resolver.operand(comparison.leftOperand),
                  let rhs = resolver.operand(comparison.rightOperand),
                  lhs == .version || rhs == .version, let symbol = resolver.resolved(operation),
                  symbol == ["Swift", "String", operation.text + "(_:_:)"] ||
                    symbol == ["Swift", "Comparable", operation.text + "(_:_:)"] else { return nil }
            let location = Location(file: file, position: operation.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}

private extension LexicographicVersionComparisonRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var comparisons = [InfixOperatorExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["<", "<=", ">", ">="].contains(token.text) else { return }
            comparisons.append(node)
        }
    }
}
