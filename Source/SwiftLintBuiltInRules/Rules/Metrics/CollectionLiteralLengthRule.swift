import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CollectionLiteralLengthRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 10, error: 20)

    static let description = RuleDescription(
        identifier: "collection_literal_length",
        name: "Collection Literal Length",
        description: "Limit the number of entries in array and dictionary literals",
        rationale: """
            This optional metric counts the direct entries of each array or dictionary literal. Each dictionary
            key-value pair counts once, and nested literals are measured independently. A violation is reported
            when the count exceeds a configured threshold. The default warning and error thresholds, 10 and 20,
            are project choices; calibrate them for the codebase. Exclude generated files or fixtures through the
            regular SwiftLint configuration when they should not be measured.

            All syntactically present conditional-compilation branches are checked, including inactive branches;
            this rule does not resolve build settings. Macros are not expanded: a macro expression in a literal
            counts as one visible element, and literal arguments visible in macro syntax are checked separately.
            No claim is made about elements produced by expansions or other runtime values. Literals containing
            syntax errors are skipped independently. This rule does not correct source code.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "let values: [Int] = []",
            "let values: [String: Int] = [:]",
            "let values = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]",
            "let values = [1, 2]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = [[1, 2], [3, 4]]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = [\"a\": 1, \"b\": 2]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = [#makeElement(), 1]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = [1, 2, ".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let values = ↓[0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]",
            "let values = ↓[1, 2, 3]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = ↓[1, 2, 3, 4]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = ↓[\"a\": 1, \"b\": 2, \"c\": 3]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = [↓[1, 2, 3], [4, 5]]".asExample(configuration: ["warning": 2, "error": 3]),
            "let values = ↓[↓[1, 2, 3], [4], [5]]".asExample(configuration: ["warning": 2, "error": 3]),
            "#if DEBUG\nlet a = ↓[1, 2, 3]\n#else\nlet a = ↓[4, 5, 6]\n#endif".asExample(configuration: [
                "warning": 2,
                "error": 3,
            ]),
            "#makeValue(↓[1, 2, 3])".asExample(configuration: ["warning": 2, "error": 3]),
            "let emoji = \"😀\"; let values = ↓[1, 2, 3]".asExample(configuration: ["warning": 2, "error": 3]),
        ])
    )
}

private extension CollectionLiteralLengthRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ArrayExprSyntax) {
            guard !node.hasError else { return }
            check(count: node.elements.count, opening: node.leftSquare)
        }

        override func visitPost(_ node: DictionaryExprSyntax) {
            guard !node.hasError, case let .elements(elements) = node.content else { return }
            check(count: elements.count, opening: node.leftSquare)
        }

        private func check(count: Int, opening: TokenSyntax) {
            guard opening.presence == .present else { return }
            for parameter in configuration.params where count > parameter.value {
                violations.append(ReasonedRuleViolation(
                    position: opening.positionAfterSkippingLeadingTrivia,
                    reason: "Collection literal has \(count) entries; the limit is \(parameter.value)",
                    severity: parameter.severity
                ))
                return
            }
        }
    }
}
