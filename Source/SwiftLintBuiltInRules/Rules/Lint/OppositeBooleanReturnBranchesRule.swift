import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OppositeBooleanReturnBranchesRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "opposite_boolean_return_branches",
        name: "Opposite Boolean Return Branches",
        description: "Review opposite Boolean returns in both branches of a simple if",
        rationale: """
            This optional advisory reports a statement-form `if` and explicit `else` whose bodies each contain
            exactly one `return` of opposite written Boolean literals: `true` and `false`, or the reverse. An
            `else if`, conditional binding, multiple conditions, other return values, and additional statements
            are outside this narrow check.

            The rule does not resolve condition or result types, overloaded operators, effects, or result-builder
            behavior. It makes no claim that returning or negating the condition would preserve type, evaluation,
            or behavior. It offers no automatic correction or branch rewrite. Comments inside the `if` syntax,
            attributed contexts, macros, conditional compilation, and malformed nodes are skipped. Comments
            immediately before or after the `if` are outside the checked syntax. Matching literals are outside
            this check; `implicit_return` checks configurable single-return bodies.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f() -> Bool { if ready { return true } else { return true } }",
            "func f() -> Bool { if ready { return true } else { return other } }",
            "func f() -> Bool { if ready { return true } else if other { return false } else { return true } }",
            "func f() -> Bool { if let value = value { return true } else { return false } }",
            "func f() -> Bool { if ready { /* explanation */ return true } else { return false } }",
            "@MainActor func f() -> Bool { if ready { return true } else { return false } }",
            "let value = if ready { true } else { false }",
        ]),
        triggeringExamples: #examples([
            "func f() -> Bool { ↓if ready { return true } else { return false } }",
            "func f() -> Bool { ↓if check() { return false } else { return true } }",
        ])
    )
}

private extension OppositeBooleanReturnBranchesRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, node.ifKeyword.presence == .present,
                  node.parent?.is(ExpressionStmtSyntax.self) == true,
                  !isElseIfContinuation(node),
                  let condition = node.conditions.onlyElement,
                  condition.condition.as(ExprSyntax.self) != nil,
                  let elseBody = node.elseBody?.as(CodeBlockSyntax.self),
                  let first = booleanReturn(in: node.body), let second = booleanReturn(in: elseBody),
                  first != second, !containsComment(node),
                  !containsExcludedSyntax(Syntax(node)), !hasExcludedAncestor(node) else { return }
            violations.append(node.ifKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func booleanReturn(in body: CodeBlockSyntax) -> TokenKind? {
            guard let item = body.statements.onlyElement,
                  let statement = item.item.as(ReturnStmtSyntax.self),
                  let literal = statement.expression?.as(BooleanLiteralExprSyntax.self),
                  literal.literal.presence == .present else { return nil }
            return literal.literal.tokenKind
        }

        private func isElseIfContinuation(_ node: IfExprSyntax) -> Bool {
            node.parent?.as(IfExprSyntax.self)?.elseBody?.as(IfExprSyntax.self)?.id == node.id
        }

        private func containsComment(_ node: IfExprSyntax) -> Bool {
            guard let first = node.firstToken(viewMode: .sourceAccurate),
                  let last = node.lastToken(viewMode: .sourceAccurate) else { return true }
            return node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.id != first.id && token.leadingTrivia.contains(where: isComment)) ||
                    (token.id != last.id && token.trailingTrivia.contains(where: isComment))
            }
        }

        private func isComment(_ piece: TriviaPiece) -> Bool {
            switch piece {
            case .lineComment, .blockComment, .docLineComment, .docBlockComment:
                true
            default:
                false
            }
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(MacroExpansionExprSyntax.self) ||
                node.is(MacroExpansionDeclSyntax.self) || node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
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
