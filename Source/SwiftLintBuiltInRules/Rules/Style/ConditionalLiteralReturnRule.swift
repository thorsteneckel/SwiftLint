import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ConditionalLiteralReturnRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "conditional_literal_return",
        name: "Conditional Literal Return",
        description: "Review a simple if and else returning literals",
        rationale: """
            This optional style advisory reports a statement-form `if` with one expression condition and an
            explicit `else`, when each branch contains exactly one return of a direct integer, floating-point,
            or simple, unescaped single-line string literal. Boolean and nil literals, negative numbers, escaped,
            interpolated or raw strings, conditional bindings, multiple conditions, and else-if chains are outside
            this check.
            Internal comments, conditional compilation, macros, attributed contexts, and malformed nodes are
            skipped. Comments immediately before or after the `if` do not suppress it.

            This is a review hint, not a proof that a ternary or an `if` expression is equivalent, available,
            or clearer. Result types, contextual inference, effects, and result-builder behavior are not resolved;
            no automatic correction is offered. `identical_boolean_return_branches` and
            `opposite_boolean_return_branches` address Boolean returns, while `conditional_returns_on_newline`
            checks layout rather than the shape of the returned values.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() -> Bool { if ready { return true } else { return false } }",
            "func f() -> Int? { if ready { return nil } else { return 1 } }",
            "func f() -> Int { if ready { return -1 } else { return 1 } }",
            "func f() -> Int { if ready { return value } else { return 1 } }",
            "func f() -> Int { if let value = value { return 1 } else { return 2 } }",
            "func f() -> Int { if ready { work(); return 1 } else { return 2 } }",
            "func f() -> Int { if ready { return 1 } else if other { return 2 } else { return 3 } }",
            "func f() -> Int { if ready { /* note */ return 1 } else { return 2 } }",
            "@MainActor func f() -> Int { if ready { return 1 } else { return 2 } }",
            "let value = if ready { 1 } else { 2 }",
        ]),
        triggeringExamples: #examples([
            "func f() -> Int { ↓if ready { return 1 } else { return 2 } }",
            "func f() -> Double { ↓if check() { return 1.0 } else { return 2.5 } }",
            "func f() -> String { ↓if ready { return \"yes\" } else { return \"no\" } }",
        ])
    )
}

private extension ConditionalLiteralReturnRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, node.ifKeyword.presence == .present,
                  node.parent?.is(ExpressionStmtSyntax.self) == true,
                  !isElseIfContinuation(node),
                  let condition = node.conditions.onlyElement, condition.condition.as(ExprSyntax.self) != nil,
                  let elseBody = node.elseBody?.as(CodeBlockSyntax.self),
                  isLiteralReturn(node.body), isLiteralReturn(elseBody),
                  !hasInternalComment(node), !containsExcludedSyntax(Syntax(node)),
                  isEligibleCallableContext(node) else { return }
            violations.append(node.ifKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func isLiteralReturn(_ body: CodeBlockSyntax) -> Bool {
            guard let item = body.statements.onlyElement,
                  let statement = item.item.as(ReturnStmtSyntax.self),
                  statement.returnKeyword.presence == .present, let value = statement.expression else { return false }
            if let integer = value.as(IntegerLiteralExprSyntax.self) {
                return integer.literal.presence == .present
            }
            if let float = value.as(FloatLiteralExprSyntax.self) {
                return float.literal.presence == .present
            }
            guard let string = value.as(StringLiteralExprSyntax.self),
                  string.openingPounds == nil, string.closingPounds == nil,
                  string.openingQuote.tokenKind == .stringQuote, string.closingQuote.tokenKind == .stringQuote else {
                return false
            }
            return string.segments.allSatisfy { segment in
                guard let text = segment.as(StringSegmentSyntax.self), text.content.presence == .present else {
                    return false
                }
                return !text.content.text.contains("\\") && !text.content.text.contains("\n") &&
                    !text.content.text.contains("\r")
            }
        }

        private func isElseIfContinuation(_ node: IfExprSyntax) -> Bool {
            node.parent?.as(IfExprSyntax.self)?.elseBody?.as(IfExprSyntax.self)?.id == node.id
        }

        private func hasInternalComment(_ node: IfExprSyntax) -> Bool {
            guard let first = node.firstToken(viewMode: .sourceAccurate),
                  let last = node.lastToken(viewMode: .sourceAccurate) else { return true }
            return node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.id != first.id && token.leadingTrivia.containsComments) ||
                    (token.id != last.id && token.trailingTrivia.containsComments)
            }
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(MacroExpansionExprSyntax.self) ||
                node.is(MacroExpansionDeclSyntax.self) || node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func isEligibleCallableContext(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            var insideCallable = false
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return false
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return false
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return false
                }
                if current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(AccessorBlockSyntax.self) ||
                    current.is(ClosureExprSyntax.self) {
                    insideCallable = true
                } else if !insideCallable, current.asProtocol((any DeclGroupSyntax).self) != nil {
                    return false
                }
                ancestor = current.parent
            }
            return insideCallable
        }
    }
}
