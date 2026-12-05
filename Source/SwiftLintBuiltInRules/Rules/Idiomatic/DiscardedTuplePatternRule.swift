import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DiscardedTuplePatternRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "discarded_tuple_pattern",
        name: "Discarded Tuple Pattern",
        description: "Use one wildcard when all tuple elements are discarded and the tuple shape is already explicit",
        rationale: """
            When a binding discards every element of a tuple, a single wildcard can express the intent. Keep \
            any explicit type and evaluate the initializer exactly once. An unannotated call may depend on \
            the tuple pattern to select an overload. Patterns in conditional matching can also select a case.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "let (name, _) = (person.name, person.age)",
            "let (_, _) = overloaded()",
            "let ((_, _), _) = (overloaded(), 0)",
            "let _ = makePair()",
            "if case (_, _) = pair { consume() }",
            "for case (_, _) in pairs { consume() }",
            "switch pair { case (_, _): consume() }",
        ]),
        triggeringExamples: #examples([
            "let ↓(_, _) = (read(), write())",
            "let ↓((_, _), _) = ((first(), second()), last())",
            "let ↓(_, _): (Int, Int) = makePair()",
            "for ↓(_, _) in [(1, 2), (3, 4)] { count += 1 }",
        ])
    )
}

private extension DiscardedTuplePatternRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: PatternBindingSyntax) {
            guard let initializer = node.initializer, node.pattern.discardsTuple,
                  node.hasExplicitType || node.pattern.matchesShape(of: initializer.value) else {
                return
            }
            violations.append(node.pattern.positionAfterSkippingLeadingTrivia)
        }

        override func visitPost(_ node: ForStmtSyntax) {
            guard node.caseKeyword == nil, node.pattern.discardsTuple,
                  let array = node.sequence.as(ArrayExprSyntax.self), !array.elements.isEmpty,
                  array.elements.allSatisfy({ node.pattern.matchesShape(of: $0.expression) }) else {
                return
            }
            violations.append(node.pattern.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension PatternSyntax {
    var discardsTuple: Bool {
        guard let tuple = `as`(TuplePatternSyntax.self), tuple.elements.count >= 2 else { return false }
        return tuple.elements.allSatisfy { element in
            element.label == nil && (element.pattern.is(WildcardPatternSyntax.self) || element.pattern.discardsTuple)
        }
    }

    func matchesShape(of value: ExprSyntax) -> Bool {
        if `is`(WildcardPatternSyntax.self) {
            return true
        }
        guard let pattern = `as`(TuplePatternSyntax.self), let tuple = value.as(TupleExprSyntax.self),
              pattern.elements.count == tuple.elements.count else { return false }
        return zip(pattern.elements, tuple.elements).allSatisfy { $0.pattern.matchesShape(of: $1.expression) }
    }
}

private extension PatternBindingSyntax {
    var hasExplicitType: Bool {
        guard let type = typeAnnotation?.type else { return false }
        return !type.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .wildcard }
    }
}
