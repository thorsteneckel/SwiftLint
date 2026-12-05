import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SingleIterationLoopRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_iteration_loop",
        name: "Single Iteration Loop",
        description: "Every path through this loop body exits before another iteration can start",
        rationale: """
            A loop ending in an unconditional return, throw or break can enter its body at most once.
            Review whether the intent is to select the first matching value. Conditions, filters and
            custom sequences can have side effects, so choosing the replacement requires understanding
            the surrounding code.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) { for n in a { if n > 0 { return }; print(n) } }",
            "func f(_ a: [Int]) { for n in a { if n < 0 { continue }; break } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) -> Int? { ↓for n in a where n > 0 { return n }; return nil }",
            "func f(_ a: Bool) { ↓while a { if a { return } else { break } } }",
        ])
    )
}

private extension SingleIterationLoopRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ForStmtSyntax) {
            check(node.body, keyword: node.forKeyword)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            check(node.body, keyword: node.whileKeyword)
        }

        override func visitPost(_ node: RepeatStmtSyntax) {
            check(node.body, keyword: node.repeatKeyword)
        }

        private func check(_ body: CodeBlockSyntax, keyword: TokenSyntax) {
            guard !body.hasError, Self.alwaysExits(body.statements),
                  body.tokens(viewMode: .sourceAccurate).allSatisfy({ token in
                      switch token.tokenKind {
                      case .keyword(.continue), .keyword(.defer), .pound, .poundIf: false
                      case .keyword(.break): token.parent?.as(BreakStmtSyntax.self)?.label == nil
                      default: true
                      }
                  }) else { return }
            violations.append(keyword.positionAfterSkippingLeadingTrivia)
        }

        private static func alwaysExits(_ statements: CodeBlockItemListSyntax) -> Bool {
            guard let last = statements.last?.item else { return false }
            if last.is(ReturnStmtSyntax.self) || last.is(ThrowStmtSyntax.self) || last.is(BreakStmtSyntax.self) {
                return true
            }
            let expression = last.as(ExpressionStmtSyntax.self)?.expression ?? last.as(ExprSyntax.self)
            if let conditional = expression?.as(IfExprSyntax.self) {
                return allBranchesExit(conditional)
            }
            guard let selection = expression?.as(SwitchExprSyntax.self) else { return false }
            let cases = selection.cases.compactMap { $0.as(SwitchCaseSyntax.self) }
            guard cases.count == selection.cases.count,
                  cases.contains(where: { $0.label.is(SwitchDefaultLabelSyntax.self) })
            else { return false }
            return cases.allSatisfy { branch in
                // A break can bypass a later return in this case and exit only the switch.
                !branch.statements.tokens(viewMode: .sourceAccurate).contains {
                    $0.tokenKind == .keyword(.break) || $0.tokenKind == .keyword(.fallthrough)
                } && alwaysExits(branch.statements)
            }
        }

        private static func allBranchesExit(_ conditional: IfExprSyntax) -> Bool {
            guard alwaysExits(conditional.body.statements) else { return false }
            if let alternative = conditional.elseBody?.as(CodeBlockSyntax.self) {
                return alwaysExits(alternative.statements)
            }
            guard let chained = conditional.elseBody?.as(IfExprSyntax.self) else { return false }
            return allBranchesExit(chained)
        }
    }
}
