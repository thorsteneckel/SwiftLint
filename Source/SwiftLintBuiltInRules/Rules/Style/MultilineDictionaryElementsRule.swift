import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MultilineDictionaryElementsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "multiline_dictionary_elements",
        name: "Multiline Dictionary Elements",
        description: "Place each entry of a multiline dictionary literal on a separate line",
        rationale: """
            This rule compares the end of each value with the start of the next key. It also reports when a multiline
            value ends on the same line where the next key starts. Commas and comments do not count as entries.
            Nested dictionary literals are checked independently. Literals containing syntax errors, including errors
            in child nodes, are not checked. Projects can disable the rule for compact tables or exclude generated
            fixtures when that layout is intentional.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let values: [String: Int] = [:]",
            "let values = [\"first\": 1, \"second\": 2]",
            "let values = [\"first\": 1, /* comment\r\ncontinues */ \"second\": 2]",
            "let values = [\"first\": 1, \"second\": ,\n    \"third\": 3]"
                .asExample(excludeFromDocumentation: true),
            "let values = [\"first\": 1, \"second\": 2,\n".asExample(excludeFromDocumentation: true),
            """
            let values = [
                "first": 1,
                "second": 2,
                "third": 3,
            ]
            """,
            """
            let values = [
                "outer": ["first": 1, "second": 2],
                "other": ["third": 3, "fourth": 4],
            ]
            """,
            """
            let values = [
                "first": 1
                , "second": 2
            ]
            """,
            """
            #if DEBUG
            let values = [
                "first": 1,
                "second": 2,
            ]
            #endif
            """,
        ]),
        triggeringExamples: #examples([
            "let values = [\"first\": 1, ↓\"second\": 2,\r\n    \"third\": 3]",
            """
            let values = [
                "first": 1, ↓"second": 2,
                "third": 3,
            ]
            """,
            """
            let values = [
                "first": 1, /* comment */ ↓"second": 2,
            ]
            """,
            """
            let values = [
                "first": makeValue(
                    argument
                ), ↓"second": 2
            ]
            """,
            """
            let values = [
                "😀": 1, ↓"other": 2,
                "last": 3,
            ]
            """,
            """
            let values = [
                "outer": ["first": 1, ↓"second": 2,
                          "third": 3], ↓"other": 4
            ]
            """,
            """
            let values = [
                "outer": ["first": 1, ↓"second": 2,
                          "third": 3], "bad":
            ]
            """.asExample(excludeFromDocumentation: true),
            "let text = \"\"\"\n\\([\"first\": 1, ↓\"second\": 2,\n \"third\": 3])\n\"\"\""
                .asExample(testWrappingInString: false),
            """
            #if DEBUG
            let values = [
                "first": 1, ↓"second": 2,
            ]
            #endif
            """,
        ])
    )
}

private extension MultilineDictionaryElementsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: DictionaryExprSyntax) {
            guard !node.hasError, case let .elements(elements) = node.content,
                  locationConverter.location(for: node.leftSquare.positionAfterSkippingLeadingTrivia).line !=
                      locationConverter.location(for: node.rightSquare.positionAfterSkippingLeadingTrivia).line else {
                return
            }
            for (previous, current) in zip(elements, elements.dropFirst()) {
                let previousEnd = previous.value.endPositionBeforeTrailingTrivia
                let previousLine = locationConverter.location(for: previousEnd).line
                let currentPosition = current.key.positionAfterSkippingLeadingTrivia
                if previousLine == locationConverter.location(for: currentPosition).line {
                    violations.append(currentPosition)
                }
            }
        }
    }
}
