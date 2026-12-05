@_spi(Experimental)
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct LabelVariableCollisionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "label_variable_collision",
        name: "Label Variable Collision",
        description: "A jump label should be distinct from the local variables visible at the jump",
        rationale: """
            A label identifies the target of a `break` or `continue`. Giving a local variable or parameter the \
            same name can make it harder to distinguish the two when reading the jump. This rule checks the \
            reference to the label. An unused label or a label matching only a property or global is allowed.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ item: Int) { outer: while true { break outer } }",
            "func f(_ outer: Int) { outer: while true { break } }",
            "func f() { outer: while true { break outer }; let outer = 1 }",
            "func f() { if let outer = value { use(outer) }; outer: while true { break outer } }",
            "struct Box { let outer: Int; func f() { outer: while true { break outer } } }",
            "let outer = 0; func f() { outer: while true { break outer } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ outer: Int) { outer: while true { break ↓outer } }",
            "func f() { let outer = 1; outer: while next() { continue ↓outer } }",
            "func f() { outer: for outer in values { break ↓outer } }",
            "func f() { if let outer = value { outer: while next() { continue ↓outer } } }",
            "func f(_ `repeat`: Int) { `repeat`: while true { break ↓`repeat` } }",
        ])
    )
}

private extension LabelVariableCollisionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: BreakStmtSyntax) {
            check(node.label)
        }

        override func visitPost(_ node: ContinueStmtSyntax) {
            check(node.label)
        }

        private func check(_ label: TokenSyntax?) {
            guard let label, let identifier = Identifier(label),
                  label.lookupLabeledStmts().contains(where: {
                      Identifier($0.label)?.name.utf8.elementsEqual(identifier.name.utf8) == true
                  }),
                  label.hasVisibleLocal(named: identifier) else {
                return
            }
            violations.append(label.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension TokenSyntax {
    func hasVisibleLocal(named identifier: Identifier) -> Bool {
        for result in lookup(identifier) {
            // A member lookup may hide declarations from an enclosing scope.
            if case .lookForMembers = result {
                return false
            }
            for name in result.names where name.identifier.name.utf8.elementsEqual(identifier.name.utf8) {
                guard name.isInSameCompilationBranch(as: self) else { continue }
                return name.isVariable
            }
        }
        return false
    }
}

private extension LookupName {
    var isVariable: Bool {
        switch self {
        case .implicit(.error), .implicit(.newValue), .implicit(.oldValue):
            return true
        default:
            switch syntax.kind {
            case .identifierPattern, .functionParameter, .closureParameter,
                 .closureShorthandParameter, .closureCapture, .accessorParameters:
                return true
            default:
                return false
            }
        }
    }

    func isInSameCompilationBranch(as use: TokenSyntax) -> Bool {
        let useAncestors = sequence(first: Syntax(use), next: \.parent)
        return sequence(first: Syntax(syntax), next: \.parent)
            .filter { $0.is(IfConfigClauseSyntax.self) }
            .allSatisfy { clause in useAncestors.contains { $0.id == clause.id } }
    }
}
