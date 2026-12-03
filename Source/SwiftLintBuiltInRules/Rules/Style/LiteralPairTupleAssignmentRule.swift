import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct LiteralPairTupleAssignmentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "literal_pair_tuple_assignment",
        name: "Literal Pair Tuple Assignment",
        description: "Review a tuple assignment of two integer literals to distinct names",
        rationale: """
            This optional project-style advisory reports a direct assignment statement written as a pair of
            distinct simple ASCII identifiers on the left and two direct integer literals on the right. It does
            not inspect declarations, swaps, discarded or repeated targets, member or subscript targets, labels,
            nested tuples, negative or computed values, comments within the assignment, malformed expressions,
            macros, or attributed contexts. Conditional-compilation branches are inspected as written. Comments
            immediately before or after an assignment do not suppress it.

            This is a spelling-based review hint, not proof that the names are independent local variables. They
            may refer to properties with setters or observers, and assignment and evaluation order can matter.
            Literal types, bindings, and effects are not resolved. Splitting the assignment is not assumed to be
            equivalent, and no automatic correction is offered. `duplicate_tuple_assignment_target` checks
            repeated targets; `one_variable_per_declaration` concerns declarations rather than assignments.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() { let (left, right) = (1, 2) }",
            "func f() { (left, left) = (1, 2) }",
            "func f() { (left, _) = (1, 2) }",
            "func f() { (left, right) = (right, left) }",
            "func f() { (self.left, right) = (1, 2) }",
            "func f() { (values[index], right) = (1, 2) }",
            "func f() { (left, right) = (-1, 2) }",
            "func f() { (left, right) = (compute(), 2) }",
            "func f() { (left, /* note */ right) = (1, 2) }",
            "@MainActor func f() { (left, right) = (1, 2) }",
            "func f() { #example({ (left, right) = (1, 2) }) }",
        ]),
        triggeringExamples: #examples([
            "func f() { ↓(left, right) = (1, 2) }",
            "func f() { ↓(left, right) = (0, 0) }",
            "func f() { ↓(left, right) = (0x1, 2_000) }",
        ])
    )
}

private extension LiteralPairTupleAssignmentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SequenceExprSyntax) {
            guard !node.hasError, node.parent?.is(CodeBlockItemSyntax.self) == true,
                  !hasExcludedAncestor(node), node.elements.count == 3 else { return }
            let elements = Array(node.elements)
            guard let targets = elements[0].as(TupleExprSyntax.self), elements[1].is(AssignmentExprSyntax.self),
                  let values = elements[2].as(TupleExprSyntax.self), let targetElements = pairElements(targets),
                  let valueElements = pairElements(values),
                  let first = simpleIdentifier(targetElements[0].expression),
                  let second = simpleIdentifier(targetElements[1].expression), first != second,
                  valueElements.allSatisfy(isIntegerLiteral), !hasInternalComment(node) else { return }
            violations.append(targets.leftParen.positionAfterSkippingLeadingTrivia)
        }

        private func pairElements(_ tuple: TupleExprSyntax) -> [LabeledExprSyntax]? {
            guard tuple.leftParen.presence == .present, tuple.rightParen.presence == .present,
                  tuple.elements.count == 2 else { return nil }
            let elements = Array(tuple.elements)
            guard elements.allSatisfy({ $0.label == nil && $0.colon == nil }),
                  elements[0].trailingComma?.presence == .present, elements[1].trailingComma == nil else {
                return nil
            }
            return elements
        }

        private func simpleIdentifier(_ expression: ExprSyntax) -> String? {
            guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
                  reference.baseName.presence == .present, case .identifier = reference.baseName.tokenKind else {
                return nil
            }
            let name = reference.baseName.text
            guard name != "_", let first = name.utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) || first == 95,
                  name.utf8.dropFirst().allSatisfy({
                      (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
                  }) else { return nil }
            return name
        }

        private func isIntegerLiteral(_ element: LabeledExprSyntax) -> Bool {
            guard let literal = element.expression.as(IntegerLiteralExprSyntax.self) else { return false }
            return literal.literal.presence == .present
        }

        private func hasInternalComment(_ node: SequenceExprSyntax) -> Bool {
            guard let first = node.firstToken(viewMode: .sourceAccurate),
                  let last = node.lastToken(viewMode: .sourceAccurate) else { return true }
            return node.tokens(viewMode: .sourceAccurate).contains { token in
                (token.id != first.id && token.leadingTrivia.containsComments) ||
                    (token.id != last.id && token.trailingTrivia.containsComments)
            }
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
