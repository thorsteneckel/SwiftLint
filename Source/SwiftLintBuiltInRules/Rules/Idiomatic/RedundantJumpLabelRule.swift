import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RedundantJumpLabelRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_jump_label",
        name: "Redundant Jump Label",
        description: "Omit the label on a break or continue that already targets the same statement",
        rationale: """
            An unlabeled `break` exits the nearest loop or switch. An unlabeled `continue` starts the next \
            iteration of the nearest loop, even inside a switch. A label can be useful on one jump and redundant \
            on another, so this rule reports each reference independently.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "outer: for x in xs { for y in ys { break outer } }",
            "outer: while work() { switch value { default: break outer } }",
            "done: do { if failed { break done } }",
            "outer: while work() { continue }",
        ]),
        triggeringExamples: #examples([
            "outer: while work() { break ↓outer }",
            "outer: for x in xs { if skip(x) { continue ↓outer } }",
            "outer: while work() { switch value { default: continue ↓outer } }",
            "choice: switch value { default: break ↓choice }",
            "again: repeat { continue ↓again } while work()",
        ])
    )
}

private extension RedundantJumpLabelRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: BreakStmtSyntax) {
            check(node.label, allowsSwitch: true)
        }

        override func visitPost(_ node: ContinueStmtSyntax) {
            check(node.label, allowsSwitch: false)
        }

        private func check(_ label: TokenSyntax?, allowsSwitch: Bool) {
            guard let label, let name = Identifier(label)?.name else { return }
            for ancestor in sequence(first: Syntax(label), next: \.parent) {
                switch ancestor.kind {
                case .forStmt, .repeatStmt, .whileStmt:
                    reportIfMatching(ancestor.parent, name: name, label: label)
                    return
                case .switchExpr where allowsSwitch:
                    if ancestor.parent?.is(ExpressionStmtSyntax.self) == true {
                        reportIfMatching(ancestor.parent?.parent, name: name, label: label)
                    }
                    return
                case .labeledStmt:
                    // The explicit target is closer than any implicit target.
                    if ancestor.hasLabel(named: name) {
                        return
                    }
                case .closureExpr, .functionDecl, .memberBlock, .accessorDecl, .initializerDecl,
                     .deinitializerDecl, .subscriptDecl, .deferStmt:
                    return
                default:
                    break
                }
            }
        }

        private func reportIfMatching(_ target: Syntax?, name: String, label: TokenSyntax) {
            if target?.hasLabel(named: name) == true {
                violations.append(label.positionAfterSkippingLeadingTrivia)
            }
        }
    }
}

private extension Syntax {
    func hasLabel(named name: String) -> Bool {
        guard let label = `as`(LabeledStmtSyntax.self)?.label, let identifier = Identifier(label) else { return false }
        return identifier.name.utf8.elementsEqual(name.utf8)
    }
}
