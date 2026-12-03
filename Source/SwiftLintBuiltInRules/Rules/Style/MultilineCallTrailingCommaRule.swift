import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MultilineCallTrailingCommaRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "multiline_call_trailing_comma",
        name: "Multiline Call Trailing Comma",
        description: "Review multiline calls without a trailing argument comma",
        rationale: """
            This optional style policy reports the last argument of a function call when a line break separates
            an argument from a parenthesis or another argument and the last argument has no trailing comma.
            Line breaks inside a comment in one of these gaps count. Line breaks only within an argument,
            including between its label and expression or inside a closure or string, do not make the surrounding
            call multiline. The finding is placed at the end of the last argument. The rule checks nested calls
            separately, skips malformed calls and calls within macros or attributes, and does not check tuple,
            subscript, macro or attribute argument lists. It checks all conditional-compilation branches without
            evaluating their conditions. It provides no correction.

            Trailing commas in call arguments require a Swift 6.1 or later compiler; selecting Swift 5 language
            mode in a newer compiler does not establish compatibility with older compilers. Enable this rule only
            when every supported target toolchain that compiles the checked source supports the syntax. Projects
            using `opt_in_rules: all` also enable this rule unless it is explicitly disabled. Coordinate this
            policy with swift-format's `multilineTrailingCommaBehavior`, which can enforce a conflicting style.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "call(value: 1)",
            "call(value: 1,)",
            "call(\n    value: 1,\n)",
            "call(\n    first: 1,\n    second: 2,\n)",
            "call(\"\"\"\ntext\n\"\"\")",
            "let value = (\n    1,\n    2\n)",
            "#example(call(\n    value: 1\n))",
            "@Example(call(\n    value: 1\n)) var value = 0",
            "call(\n    value: 1".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "call(\n    value: 1↓\n)",
            "call(first: 1,\n     second: 2↓)",
            "call(first: 1 /* comment\ncontinues */, second: 2↓)",
            "call(\n    first: 1,\n    second: 2↓\n)",
            "call(\n    value: 1↓ // comment\n)",
            "call(\n    value: 1↓\n) { work() }",
        ])
    )
}

private extension MultilineCallTrailingCommaRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node),
                  let left = node.leftParen, left.presence == .present,
                  let right = node.rightParen, right.presence == .present,
                  let first = node.arguments.first, let last = node.arguments.last,
                  last.trailingComma == nil else { return }

            var multiline = containsLineBreak(from: left.endPositionBeforeTrailingTrivia,
                                              to: first.positionAfterSkippingLeadingTrivia) ||
                containsLineBreak(from: last.endPositionBeforeTrailingTrivia,
                                  to: right.positionAfterSkippingLeadingTrivia)
            for (previous, next) in zip(node.arguments, node.arguments.dropFirst()) {
                guard let comma = previous.trailingComma, comma.presence == .present else { return }
                multiline = multiline || containsLineBreak(from: previous.expression.endPositionBeforeTrailingTrivia,
                                                           to: next.positionAfterSkippingLeadingTrivia)
            }
            if multiline {
                violations.append(last.endPositionBeforeTrailingTrivia)
            }
        }

        private func containsLineBreak(from start: AbsolutePosition, to end: AbsolutePosition) -> Bool {
            let lower = start.utf8Offset
            let upper = end.utf8Offset
            guard lower >= 0, lower < upper, upper <= bytes.count else { return false }
            return bytes[lower..<upper].contains { $0 == 10 || $0 == 13 }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
