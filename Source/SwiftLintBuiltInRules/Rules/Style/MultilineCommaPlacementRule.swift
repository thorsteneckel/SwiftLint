import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MultilineCommaPlacementRule: Rule {
    var configuration = MultilineCommaPlacementConfiguration()

    static let description = RuleDescription(
        identifier: "multiline_comma_placement",
        name: "Multiline Comma Placement",
        description: "Keep separator commas on the configured side of a line break",
        rationale: """
            A separator can stay with the preceding element (`trailing`, the default) or with the
            following element (`leading`). This applies to argument lists, tuple expressions,
            function parameters, arrays and dictionaries. A comma after the last element has
            no following element and is governed separately by rules such as `trailing_comma`.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "call(first,\n     second)",
            "let values = [first, second,]",
            "let values = [\n    first, // explanation\n    second,\n]",
            "let text = \"comma, on this line\"",
        ]),
        triggeringExamples: #examples([
            "call(first\n    ↓, second)",
            "let values = [first\n    ↓, second]",
            "let values = [key: first\n    ↓, other: second]",
            "func call(_ first: Int\n    ↓, _ second: Int) {}",
            "let pair = (first\n    ↓, second)",
        ])
    )
}

private extension MultilineCommaPlacementRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: LabeledExprListSyntax) {
            check(node)
        }

        override func visitPost(_ node: FunctionParameterListSyntax) {
            check(node)
        }

        override func visitPost(_ node: ArrayElementListSyntax) {
            check(node)
        }

        override func visitPost(_ node: DictionaryElementListSyntax) {
            check(node)
        }

        private func check<List: SyntaxCollection>(_ list: List) where List.Element: WithTrailingCommaSyntax {
            for (element, next) in zip(list, list.dropFirst()) {
                guard !element.hasError, !next.hasError,
                      let comma = element.trailingComma, comma.presence == .present,
                      let previous = comma.previousToken(viewMode: .sourceAccurate) else { continue }
                let neighbor = configuration.position == .trailing
                    ? previous.endPositionBeforeTrailingTrivia
                    : next.positionAfterSkippingLeadingTrivia
                if locationConverter.location(for: comma.positionAfterSkippingLeadingTrivia).line !=
                    locationConverter.location(for: neighbor).line {
                    violations.append(comma.positionAfterSkippingLeadingTrivia)
                }
            }
        }
    }
}
