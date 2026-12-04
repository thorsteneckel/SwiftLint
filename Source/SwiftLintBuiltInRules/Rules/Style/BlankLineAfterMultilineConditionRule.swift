import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineAfterMultilineConditionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_after_multiline_condition",
        name: "Blank Line After Multiline Condition",
        description: "Separate a multiline condition from the following body with a blank line",
        rationale: """
            This optional style checks nonempty, multiline bodies of `if`, `while`, and `guard` conditions,
            including an `if` used as an expression. An unconditional `else` body is not checked; an `else if`
            is checked independently. The rule also examines such constructs inside macro arguments without
            resolving the macro.
            A condition is considered multiline when its source from the first to the last condition token
            contains a line break, including one inside a comment, string literal, or closure. A line break only
            between the keyword and condition, or only before the opening brace or `else`, does not count.
            Empty bodies, bodies starting on the brace line, bodies beginning with a directive or macro, and
            gaps containing comments or non-ASCII whitespace are skipped. A syntax error anywhere in the
            checked construct, including its `else` branch, causes it to be skipped. It does not cover `switch`
            cases or `catch` clauses. For LF source, this preference conflicts with
            `vertical_whitespace_opening_braces` when that rule is available; enable only one of these policies
            for affected code. `opt_in_rules: all` also enables this rule unless it is explicitly disabled.
            The rule does not provide automatic correction.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "if a, b {\n    work()\n}",
            "if\n    a {\n    work()\n}",
            "if a\n{\n    work()\n}",
            "if a,\n    b {\n\n    work()\n}",
            "if a,\n    b { work() }",
            "if a,\n    b {}",
            "if a,\n    b {\n    // explanation\n    work()\n}",
            "if a,\n    b {\n    #if DEBUG\n    work()\n    #endif\n}",
            "guard a,\n    b else { return }",
        ]),
        triggeringExamples: #examples([
            "if a,\n    b {\n    ↓work()\n}",
            "while a,\n    b {\n    ↓work()\n}",
            "guard a,\n    b else {\n    ↓return\n}",
            "if a { work() } else if b,\n    c {\n    ↓work()\n}",
        ])
    )
}

private extension BlankLineAfterMultilineConditionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError else { return }
            check(conditions: node.conditions, body: node.body)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            guard !node.hasError else { return }
            check(conditions: node.conditions, body: node.body)
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            guard !node.hasError else { return }
            check(conditions: node.conditions, body: node.body)
        }

        private func check(conditions: ConditionElementListSyntax, body: CodeBlockSyntax) {
            guard let firstCondition = conditions.first, let lastCondition = conditions.last,
                  let firstToken = firstCondition.firstToken(viewMode: .sourceAccurate),
                  let lastToken = lastCondition.lastToken(viewMode: .sourceAccurate),
                  firstToken.presence == .present, lastToken.presence == .present,
                  body.leftBrace.presence == .present,
                  let firstItem = body.statements.first,
                  let bodyToken = firstItem.firstToken(viewMode: .sourceAccurate),
                  bodyToken.presence == .present, !bodyToken.text.hasPrefix("#") else { return }

            let conditionStart = firstToken.positionAfterSkippingLeadingTrivia.utf8Offset
            let conditionEnd = lastToken.endPositionBeforeTrailingTrivia.utf8Offset
            let gapStart = body.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset
            let gapEnd = bodyToken.positionAfterSkippingLeadingTrivia.utf8Offset
            guard conditionStart <= conditionEnd, conditionEnd <= bytes.count,
                  gapStart <= gapEnd, gapEnd <= bytes.count,
                  bytes[conditionStart..<conditionEnd].contains(where: { $0 == 10 || $0 == 13 }) else { return }

            let gap = bytes[gapStart..<gapEnd]
            guard gap.allSatisfy({ $0 == 9 || $0 == 10 || $0 == 13 || $0 == 32 }) else { return }
            var lineBreaks = 0
            var precedingCarriageReturn = false
            for byte in gap {
                if byte == 13 {
                    lineBreaks += 1
                } else if byte == 10 && !precedingCarriageReturn {
                    lineBreaks += 1
                }
                precedingCarriageReturn = byte == 13
            }
            if lineBreaks == 1 {
                violations.append(bodyToken.positionAfterSkippingLeadingTrivia)
            }
        }
    }
}
