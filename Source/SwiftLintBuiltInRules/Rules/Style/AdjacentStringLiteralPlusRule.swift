import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct AdjacentStringLiteralPlusRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "adjacent_string_literal_plus",
        name: "Adjacent String Literal Plus",
        description: "Review a written plus between two simple string literals",
        rationale: """
            This optional style advisory reports a written `+` whose two direct operands are ordinary single-line
            string literals with no escapes, interpolation, raw delimiters, or attached comments. Operator chains,
            including chains surrounding a parenthesized pair, are excluded. Separate tuple, array, and dictionary
            elements are not treated as part of an enclosing operator chain. The check is syntax-only: literals
            may use custom `ExpressibleByStringLiteral` types, and `+` may be overloaded or have effects. The rule
            does not infer a `String` type, establish identical values or behavior, or claim that merging is safe.

            A project may intentionally split long or localized text. Macro and attributed contexts and expressions
            inside string interpolation are skipped; conditional-compilation branches are inspected as written.
            Malformed expressions are skipped. This
            advisory does not combine literals, change comments, or provide an automatic correction.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            ##"let value = #"a"# + "b""##,
            #"let value = "a\n" + "b""#,
            #"let value = "\(item)" + "b""#,
            "let value = \"a\" /* keep */ + \"b\"",
            "let value = \"a\" + \"b\" + \"c\"",
            "let value = (\"a\" + \"b\") + \"c\"",
            "let value = \"a\" + (\"b\" + \"c\")",
            "let value = item + \"b\"",
            "@MainActor func f() { let value = \"a\" + \"b\" }",
            "let value = #example(\"a\" + \"b\")",
        ]),
        triggeringExamples: #examples([
            "let value = \"a\" ↓+ \"b\"",
            "work(\"first\" ↓+ \"second\")",
            "func f() -> String { return \"a\" ↓+ \"b\" }",
        ])
    )
}

private extension AdjacentStringLiteralPlusRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SequenceExprSyntax) {
            guard !node.hasError, node.elements.count == 3,
                  let left = node.elements.first?.as(StringLiteralExprSyntax.self),
                  let right = node.elements.last?.as(StringLiteralExprSyntax.self),
                  let operation = node.elements[node.elements.index(after: node.elements.startIndex)]
                    .as(BinaryOperatorExprSyntax.self), operation.operator.text == "+",
                  isSimpleLiteral(left), isSimpleLiteral(right), !containsComment(node),
                  !isConnectedToOuterOperator(node), !hasExcludedAncestor(node) else { return }
            violations.append(operation.operator.positionAfterSkippingLeadingTrivia)
        }

        private func isSimpleLiteral(_ node: StringLiteralExprSyntax) -> Bool {
            guard !node.hasError, node.openingPounds == nil, node.closingPounds == nil,
                  node.openingQuote.tokenKind == .stringQuote, node.closingQuote.tokenKind == .stringQuote else {
                return false
            }
            return node.segments.allSatisfy { segment in
                guard let text = segment.as(StringSegmentSyntax.self), text.content.presence == .present else {
                    return false
                }
                return !text.content.text.contains("\\") && !text.content.text.contains("\n") &&
                    !text.content.text.contains("\r")
            }
        }

        private func containsComment(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                token.leadingTrivia.containsComments || token.trailingTrivia.containsComments
            }
        }

        private func isConnectedToOuterOperator(_ node: SequenceExprSyntax) -> Bool {
            var current = Syntax(node)
            while let parent = current.parent {
                if parent.is(SequenceExprSyntax.self) || parent.is(InfixOperatorExprSyntax.self) {
                    return true
                }
                if let tuple = parent.as(TupleExprSyntax.self) {
                    guard !tuple.hasError else { return true }
                    guard let element = tuple.elements.onlyElement, element.label == nil,
                          element.colon == nil, element.trailingComma == nil else { return false }
                }
                if parent.is(FunctionCallExprSyntax.self) || parent.is(SubscriptCallExprSyntax.self) ||
                    parent.is(ArrayExprSyntax.self) || parent.is(DictionaryExprSyntax.self) ||
                    parent.is(ClosureExprSyntax.self) || parent.is(CodeBlockItemSyntax.self) ||
                    parent.is(InitializerClauseSyntax.self) || parent.is(ReturnStmtSyntax.self) {
                    return false
                }
                current = parent
            }
            return false
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) || current.is(ExpressionSegmentSyntax.self) {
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
