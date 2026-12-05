import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineBetweenCallArgumentsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_between_call_arguments",
        name: "Blank Line Between Call Arguments",
        description: "Review blank lines between adjacent call arguments",
        rationale: """
            A project may choose to keep adjacent call arguments together without a blank physical line. This
            optional advisory checks whitespace-only gaps between written function call arguments, allowing
            spaces, tabs, LF, CRLF and CR. It reports the following argument and checks nested calls separately.
            Gaps with comments, other characters or missing commas are skipped, as are malformed, macro and
            attributed contexts. Blank lines inside an argument or beside the parentheses are not checked.

            Blank lines can intentionally group related arguments. The rule does not remove whitespace or offer
            automatic correction. Coordinate it with general vertical-whitespace settings and formatters.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "call(first: 1, second: 2)",
            "call(\n    first: 1,\n    second: 2\n)",
            "call(\n\n    first: 1\n\n)",
            "call(first: 1,\n    // Group explanation\n\n    second: 2)",
            "call(first: 1,\n    /* Group explanation */\n\n    second: 2)",
            "call(first: {\n\n    work()\n}, second: 2)",
            "#example(call(first: 1,\n\nsecond: 2))",
            "@Example var x = call(first: 1,\n\nsecond: 2)",
            "call(first: 1,\n\n".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "call(first: 1,\n\n↓second: 2)",
            "call(first: 1,\n  \n↓second: 2)",
            "call(first: 1,\r\n\r\n↓second: 2)",
            "call(first: 1,\r\r↓second: 2)",
            "call(first: 1,\n\n↓second: 2,\n\n↓third: 3)",
            "call(first: nested(one: 1,\n\n↓two: 2), second: 2)",
        ])
    )
}

private extension BlankLineBetweenCallArgumentsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            for (previous, next) in zip(node.arguments, node.arguments.dropFirst()) {
                guard let comma = previous.trailingComma, comma.presence == .present else { continue }
                let start = comma.endPositionBeforeTrailingTrivia.utf8Offset
                let end = next.positionAfterSkippingLeadingTrivia.utf8Offset
                guard containsBlankLine(from: start, to: end) else { continue }
                violations.append(next.positionAfterSkippingLeadingTrivia)
            }
        }

        private func containsBlankLine(from start: Int, to end: Int) -> Bool {
            guard start >= 0, start < end, end <= bytes.count else { return false }
            var index = start
            var lineBreaks = 0
            while index < end {
                switch bytes[index] {
                case 32, 9:
                    index += 1
                case 13:
                    lineBreaks += 1
                    index += 1
                    if index < end, bytes[index] == 10 {
                        index += 1
                    }
                case 10:
                    lineBreaks += 1
                    index += 1
                default:
                    return false
                }
            }
            return lineBreaks >= 2
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
