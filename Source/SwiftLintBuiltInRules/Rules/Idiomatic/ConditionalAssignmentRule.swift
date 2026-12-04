import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct ConditionalAssignmentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "conditional_assignment",
        name: "Conditional Assignment",
        description: "Use an `if` or `switch` expression when every branch assigns a value to the same local variable.",
        rationale: """
            A single assignment makes the common destination visible before the condition. Each branch must contain
            one assignment, so the existing local variable supplies the contextual type for the resulting expression.
            Branches containing a conditional cast are excluded for compatibility with Swift 5.9.
            """,
        kind: .idiomatic,
        minSwiftVersion: .fiveDotNine,
        nonTriggeringExamples: #examples([
            "func f() { var n = 0; if ready { n = 1 } }",
            "func f() { var a = 0, b = 0; if ready { a = 1 } else { b = 2 } }",
            "func f() { var n = 0; if ready { log(); n = 1 } else { n = 2 } }",
            "func f() { let n = if ready { 1 } else { 2 } }",
            "func f() { if ready { obj.value = 1 } else { obj.value = 2 } }",
            "func f() { var a = [0]; if ready { a[0] = 1 } else { a[0] = 2 } }",
            "func f() { var n: Int?; if ready { n = value as? Int } else { n = nil } }",
            "class C { var n = 0; func f() { if ready { n = 1 } else { n = 2 } } }",
            "func f() { var n = 0; switch code { case 0: n = 1; default: break } }",
            "var n = 0; func f() { if ready { n = 1 } else { n = 2 } }",
            "func f() { var n = 0; if a { n += 1 } else { n += 2 } }",
            "func f() { var n = 0; if a { n = 1 } else if b { n = 2 } }",
            "func f() { var n: Int { get { 0 } set {} }; if a { n = 1 } else { n = 2 } }",
        ]),
        triggeringExamples: #examples([
            "func f() { let n: Int; ↓if ready { n = 1 } else { n = 2 } }",
            "func f() { let color: Color; ↓if ready { color = .red } else { color = .blue } }",
            "func f() { var n = 0; ↓if a { n = 1 } else if b { n = 2 } else { n = 3 } }",
            "func f() { var n = 0; ↓switch state { case .ready: n = 1; case .waiting: n = 0 } }",
        ])
    )
}

private extension ConditionalAssignmentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard node.parent?.is(ExpressionStmtSyntax.self) == true else { return }
            var branches = [node.body.statements]
            var alternative = node.elseBody
            while case let .ifExpr(next) = alternative {
                branches.append(next.body.statements)
                alternative = next.elseBody
            }
            if case let .codeBlock(last) = alternative {
                check(branches + [last.statements], at: node.ifKeyword)
            }
        }

        override func visitPost(_ node: SwitchExprSyntax) {
            guard node.parent?.is(ExpressionStmtSyntax.self) == true else { return }
            let branches = node.cases.compactMap { $0.as(SwitchCaseSyntax.self)?.statements }
            if branches.count == node.cases.count, branches.count > 1 {
                check(branches, at: node.switchKeyword)
            }
        }

        private func check(_ branches: [CodeBlockItemListSyntax], at keyword: TokenSyntax) {
            guard let target = branches.first?.assignedLocalVariable,
                  branches.dropFirst().allSatisfy({ $0.assignedLocalVariable == target }) else { return }
            violations.append(keyword.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension CodeBlockItemListSyntax {
    var assignedLocalVariable: SyntaxIdentifier? {
        guard let assignment = onlyElement?.item.as(InfixOperatorExprSyntax.self),
              assignment.operator.is(AssignmentExprSyntax.self),
              !assignment.rightOperand.containsConditionalCast,
              let reference = assignment.leftOperand.as(DeclReferenceExprSyntax.self),
              let identifier = Identifier(reference.baseName) else { return nil }

        for result in reference.lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let pattern = names.first?.syntax.as(IdentifierPatternSyntax.self),
                      let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
                      let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                      let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
                      scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) ||
                        scope.is(SwitchCaseSyntax.self) else { return nil }
                return pattern.id
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}

private extension ExprSyntax {
    var containsConditionalCast: Bool {
        tokens(viewMode: .sourceAccurate).contains { token in
            token.tokenKind == .keyword(.as) &&
                token.nextToken(viewMode: .sourceAccurate)?.tokenKind == .postfixQuestionMark
        }
    }
}
