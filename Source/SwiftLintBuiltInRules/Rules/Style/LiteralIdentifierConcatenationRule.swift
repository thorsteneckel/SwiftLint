import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct LiteralIdentifierConcatenationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "literal_identifier_concatenation",
        name: "Literal Identifier Concatenation",
        description: "Review a written plus between a string literal and a simple name",
        rationale: """
            This optional style advisory reports an isolated written `+` with one ordinary single-line string
            literal and one simple ASCII identifier, in either order. The literal must have no escapes,
            interpolation, or raw delimiters. Member access, calls, parenthesized operands, operator chains,
            attached comments, malformed syntax, macros, attributed contexts, and expressions inside string
            interpolation are outside this check. Attached comment trivia can include comments immediately
            before or after the expression. Conditional-compilation branches are inspected as written.

            The check does not resolve the name, literal type, or `+` overload. Interpolation may select different
            conversions or behavior, and logging privacy, localization, and intended output may matter. A report
            does not establish that interpolation is appropriate or equivalent, and no correction is offered.
            `adjacent_string_literal_plus` checks a separate spelling with two literal operands.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let value = \"a\" + \"b\"",
            "let value = \"a\" + object.name",
            "let value = \"a\" + makeValue()",
            "let value = \"a\" + (item)",
            "let value = \"a\" + item + suffix",
            "let value = (\"a\" + item) + suffix",
            #"let value = "\(name)" + item"#,
            ##"let value = #"a"# + item"##,
            "let value = \"a\" /* note */ + item",
            "@MainActor func f() { let value = \"a\" + item }",
            "let value = #example(\"a\" + item)",
        ]),
        triggeringExamples: #examples([
            "let value = \"hello \" ↓+ name",
            "let value = name ↓+ \"!\"",
            "print(\"result: \" ↓+ value)",
        ])
    )
}

private extension LiteralIdentifierConcatenationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SequenceExprSyntax) {
            guard !node.hasError, node.elements.count == 3 else { return }
            let elements = Array(node.elements)
            guard let operation = elements[1].as(BinaryOperatorExprSyntax.self),
                  operation.operator.presence == .present, operation.operator.text == "+",
                  (isSimpleLiteral(elements[0]) && isSimpleIdentifier(elements[2])) ||
                    (isSimpleIdentifier(elements[0]) && isSimpleLiteral(elements[2])),
                  !containsComment(node), !isConnectedToOuterOperator(node),
                  !hasExcludedAncestor(node) else { return }
            violations.append(operation.operator.positionAfterSkippingLeadingTrivia)
        }

        private func isSimpleIdentifier(_ expression: ExprSyntax) -> Bool {
            guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
                  reference.baseName.presence == .present, case .identifier = reference.baseName.tokenKind else {
                return false
            }
            let name = reference.baseName.text
            guard name != "_", let first = name.utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) || first == 95 else { return false }
            return name.utf8.dropFirst().allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
            }
        }

        private func isSimpleLiteral(_ expression: ExprSyntax) -> Bool {
            guard let literal = expression.as(StringLiteralExprSyntax.self), !literal.hasError,
                  literal.openingPounds == nil, literal.closingPounds == nil,
                  literal.openingQuote.tokenKind == .stringQuote, literal.closingQuote.tokenKind == .stringQuote else {
                return false
            }
            return literal.segments.allSatisfy { segment in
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
