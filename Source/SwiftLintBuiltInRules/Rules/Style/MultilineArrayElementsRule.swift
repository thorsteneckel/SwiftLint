import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MultilineArrayElementsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "multiline_array_elements",
        name: "Multiline Array Elements",
        description: "Place each element of a multiline array literal on separate lines",
        rationale: """
            This rule compares the end of each element with the start of the next. It also reports when a multiline
            element ends on the same line where the next element starts. Commas and comments do not count as elements.
            Arrays containing syntax errors, including errors in child nodes, are not checked.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let values = [first, second, third]",
            "let values = []",
            "let values = [first, /* comment\r\ncontinues */ second]",
            "let values = [first, [1, , 2], second\n]".asExample(excludeFromDocumentation: true),
            """
            let values = [
                [first, second],
                [third, fourth]
            ]
            """,
            """
            let values = [
                first
                , second
            ]
            """,
            """
            let values = [
                first,
                second,
                third,
            ]
            """,
            """
            let values = [
                makeValue(
                    argument
                )
            ]
            """,
            """
            let values = [
                first, // comment
                second,
            ]
            """,
            """
            #if DEBUG
            let values = [
                first,
                second,
            ]
            #endif
            """,
            "let values = [first, second,\n".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            """
            let values = [
                {
                    first
                }, ↓second
            ]
            """,
            "let values = [first, ↓second,\r\n    third]",
            """
            let values = [
                first, ↓second,
                third,
            ]
            """,
            """
            let values = [
                makeValue(
                    argument
                ), ↓second
            ]
            """,
            """
            let values = [first, ↓second,
                third, ↓fourth, ↓fifth]
            """,
            """
            let values = [
                first, /* comment */ ↓second,
            ]
            """,
            """
            let values = [
                "😀", ↓"other",
                "last",
            ]
            """,
            """
            let values = [
                [first, ↓second,
                 third],
                [fourth,
                 fifth, ↓sixth],
            ]
            """,
            """
            #if DEBUG
            let values = [
                first, ↓second,
            ]
            #endif
            """,
        ])
    )
}

private extension MultilineArrayElementsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ArrayExprSyntax) {
            guard !node.hasError,
                  locationConverter.location(for: node.leftSquare.positionAfterSkippingLeadingTrivia).line !=
                      locationConverter.location(for: node.rightSquare.positionAfterSkippingLeadingTrivia).line else {
                return
            }
            for (previous, current) in zip(node.elements, node.elements.dropFirst()) {
                let previousEnd = previous.expression.endPositionBeforeTrailingTrivia
                let previousLine = locationConverter.location(for: previousEnd).line
                let currentPosition = current.expression.positionAfterSkippingLeadingTrivia
                if previousLine == locationConverter.location(for: currentPosition).line {
                    violations.append(currentPosition)
                }
            }
        }
    }
}
