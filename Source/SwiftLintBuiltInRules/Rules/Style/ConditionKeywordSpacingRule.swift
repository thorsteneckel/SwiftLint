import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ConditionKeywordSpacingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "condition_keyword_spacing",
        name: "Condition Keyword Spacing",
        description: "Review horizontal spacing before the first control-flow condition",
        rationale: """
            This optional style advisory checks the gap between `if`, `guard`, or `while` and the first condition
            token on the same line. A gap made solely of ASCII spaces and tabs is reported when it contains a tab
            or more than one space. Exactly one space is allowed. Empty gaps, line breaks, comments and other
            whitespace are skipped. The rule does not automatically correct source code.

            Conditions beginning with a parenthesis are excluded to avoid overlapping `control_statement`, even
            when the parentheses are necessary. A first condition beginning in availability, macro or attribute
            syntax is skipped; later occurrences do not suppress a finding. Conditions within macro or attribute
            arguments, malformed syntax, and the `while` of a `repeat` statement are also skipped. Written
            conditions in attributed declarations and closures are checked. Conditional-compilation branches are
            inspected as written. The distinct
            `first_condition_on_keyword_line` rule checks a multiline gap; `statement_position` and
            `function_name_whitespace` check other token pairs. Enable this rule only with a compatible formatter
            and indentation profile. No general spacing policy for other Swift keywords is implied.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "if ready {}",
            "guard ready else { return }",
            "while ready { break }",
            "if\n    ready {}",
            "if /* explanation */ ready {}",
            "if  (ready) {}",
            "if  #available(macOS 14, *) {}",
            "if  #predicate() {}",
            "repeat {} while  ready",
            "let text = \"if  ready\"",
        ]),
        triggeringExamples: #examples([
            "if  ↓ready {}",
            "@MainActor func f() { if  ↓ready {} }",
            "if  ↓ready, #available(macOS 14, *) {}",
            "guard\t↓ready else { return }".asExample(testWrappingInString: false),
            "while \t↓ready { break }".asExample(testWrappingInString: false),
            "if  ↓let value = optional {}",
            "if  ↓!ready {}",
            "if first {} else if  ↓second {}",
        ])
    )
}

private extension ConditionKeywordSpacingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            check(keyword: node.ifKeyword, conditions: node.conditions)
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            check(keyword: node.guardKeyword, conditions: node.conditions)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            check(keyword: node.whileKeyword, conditions: node.conditions)
        }

        private func check(keyword: TokenSyntax, conditions: ConditionElementListSyntax) {
            guard keyword.presence == .present, let condition = conditions.first,
                  let token = condition.firstToken(viewMode: .sourceAccurate), token.presence == .present,
                  token.tokenKind != .leftParen, !isExcludedFirstToken(token, condition: condition) else { return }
            let start = keyword.endPositionBeforeTrailingTrivia.utf8Offset
            let position = token.positionAfterSkippingLeadingTrivia
            let end = position.utf8Offset
            guard start >= 0, start < end, end <= bytes.count else { return }
            let gap = bytes[start..<end]
            guard gap.allSatisfy({ $0 == 32 || $0 == 9 }), !(gap.count == 1 && gap.first == 32) else { return }
            violations.append(position)
        }

        private func isExcludedFirstToken(_ token: TokenSyntax, condition: ConditionElementSyntax) -> Bool {
            var ancestor = token.parent
            while let current = ancestor, current.id != condition.id {
                if current.is(AvailabilityConditionSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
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
