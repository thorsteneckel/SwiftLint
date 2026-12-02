import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct TernaryConditionParensRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "ternary_condition_parens",
        name: "Ternary Condition Parens",
        description: "Review parentheses around a simple ternary condition",
        rationale: """
            A project may choose to omit parentheses around a simple ternary condition. This optional advisory
            checks folded ternaries with a single parenthesized condition whose outer form is an identifier,
            member access, call without a trailing closure, literal, negation, or selected comparison or logical
            operator. Branch expressions can have any shape. Conditions containing macros or comments, enclosing
            macro or attribute contexts, malformed expressions, multiple parentheses, and unsupported outer
            operators are outside this check. Call arguments and member bases are not restricted by operator kind.
            Expression folding may be unavailable for unsupported operator contexts. The rule does not resolve
            types or establish general precedence equivalence, and it offers no automatic correction. Changing
            source positions can affect `#column`, including through a default argument. Parentheses can improve
            readability even when optional; coordinate the chosen style with the project's formatter.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let result = ready ? yes : no",
            "let result = ((ready)) ? yes : no",
            "let result = (a <~> b) ? yes : no",
            "let result = (ready /* comment */) ? yes : no",
            "let result = (ready) /* comment */ ? yes : no",
            "let result = (check { value }) ? yes : no",
            "let result = #example((ready) ? yes : no)",
            "let result = (check(#example())) ? yes : no",
            "@Wrapper var result = (ready) ? yes : no",
            "let work = { @Sendable in (ready) ? yes : no }",
            "let result = (ready) ? yes :".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let result = ↓(ready) ? yes : no",
            "let result = ↓(`class`) ? yes : no",
            "let result = ↓(object.ready) ? 1 : 0",
            "let result = ↓(check(value)) ? yes() : object.no",
            "let result = ↓(ready()) ? yes : no",
            "let result = ↓(!ready) ? yes : no",
            "let result = ↓(a && b) ? yes : no",
            "let result = ↓(count > 0) ? yes : no",
            "let result = ↓(ready) ? yes : no // comment",
            "let result = ↓(ready) ? (a ? b : c) : no",
            "let result = outer ? (↓(ready) ? yes : no) : other",
            "let result = ↓(ready)\n    ? yes\n    : no",
            "#if DEBUG\nlet a = ↓(ready) ? yes : no\n#else\nlet b = ↓(valid) ? left : right\n#endif",
            "let emoji = \"😀\"; let result = ↓(ready) ? yes : no".asExample(testWrappingInString: false),
        ])
    )
}

private extension TernaryConditionParensRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TernaryExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node),
                  let tuple = node.condition.as(TupleExprSyntax.self),
                  tuple.leftParen.presence == .present, tuple.rightParen.presence == .present,
                  tuple.elements.count == 1, let element = tuple.elements.first,
                  element.label == nil, element.colon == nil, element.trailingComma == nil,
                  !tuple.tokens(viewMode: .sourceAccurate).contains(where: { token in
                      token.leadingTrivia.containsComments || token.trailingTrivia.containsComments
                  }),
                  !containsMacro(element.expression),
                  isSupportedCondition(element.expression) else { return }
            violations.append(tuple.leftParen.positionAfterSkippingLeadingTrivia)
        }

        private func isSupportedCondition(_ expression: ExprSyntax) -> Bool {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                guard reference.argumentNames == nil, reference.baseName.presence == .present,
                      case .identifier = reference.baseName.tokenKind else { return false }
                return true
            }
            if expression.is(MemberAccessExprSyntax.self) || expression.is(BooleanLiteralExprSyntax.self) ||
                expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
                expression.is(StringLiteralExprSyntax.self) || expression.is(NilLiteralExprSyntax.self) {
                return true
            }
            if let call = expression.as(FunctionCallExprSyntax.self) {
                return call.trailingClosure == nil && call.additionalTrailingClosures.isEmpty
            }
            if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!" {
                return isSupportedCondition(prefix.expression)
            }
            if let infix = expression.as(InfixOperatorExprSyntax.self),
               let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
               ["&&", "||", "==", "!=", "<", "<=", ">", ">=", "===", "!=="].contains(operation) {
                return isSupportedCondition(infix.leftOperand) && isSupportedCondition(infix.rightOperand)
            }
            return false
        }

        private func containsMacro(_ node: some SyntaxProtocol) -> Bool {
            if node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsMacro($0) }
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
