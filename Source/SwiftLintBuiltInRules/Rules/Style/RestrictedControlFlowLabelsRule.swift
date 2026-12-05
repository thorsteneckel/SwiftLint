import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RestrictedControlFlowLabelsRule: Rule {
    var configuration = RestrictedControlFlowLabelsConfiguration()

    static let description = RuleDescription(
        identifier: "restricted_control_flow_labels",
        name: "Restricted Control Flow Labels",
        description: "Use statement labels only on the kinds of statements allowed by the project",
        rationale: """
            Enable this rule in projects that restrict named control-flow targets. By default, it flags all \
            statement labels. Set `allow_loop_labels` or `allow_switch_labels` when jumps to those targets \
            help explain nested control flow. A label can be essential to a jump, so removal requires review.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "while next() { if stop { break } }",
            "switch value { default: break }",
            "func render(label value: Int) { draw(label: value) }",
            "let pair = (first: 1, second: 2)",
        ]),
        triggeringExamples: #examples([
            "↓outer: for x in xs { for y in ys { break outer } }",
            "↓choice: switch value { default: break choice }",
            "↓done: if ready { break done }",
            "↓attempt: do { if failed { break attempt } }",
        ])
    )
}

private extension RestrictedControlFlowLabelsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: LabeledStmtSyntax) {
            switch node.statement.kind {
            case .forStmt, .repeatStmt, .whileStmt:
                if configuration.allowLoopLabels {
                    return
                }
            case .expressionStmt:
                if configuration.allowSwitchLabels,
                   node.statement.as(ExpressionStmtSyntax.self)?.expression.is(SwitchExprSyntax.self) == true {
                    return
                }
            default:
                break
            }
            violations.append(node.label.positionAfterSkippingLeadingTrivia)
        }
    }
}
