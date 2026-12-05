import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ReassignedCatchBindingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "reassigned_catch_binding",
        name: "Reassigned Catch Binding",
        description: "Preserve the error captured by a catch binding when deriving a replacement value",
        rationale: """
            Assigning a different error to a `catch var` binding can obscure the original failure. A new local \
            can make normalization explicit. This advisory concerns direct assignment to the caught value, \
            including tuple assignment. Mutating a property or an associated value is a different operation.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "do { try work() } catch var error { let normalized = normalize(error) }",
            "do { try work() } catch var error { error.reason = reason }",
            "do { try work() } catch var error { if var error = other { error = replacement } }",
            "do { try work() } catch Failure.detail(var message) { message = detail }",
            "do { try work() } catch { log(error) }",
        ]),
        triggeringExamples: #examples([
            "do { try work() } catch var error { ↓error = replacement }",
            "do { try work() } catch var failure as Failure { ↓failure = normalize(failure) }",
            "do { try work() } catch var failure { (↓failure, count) = replacements() }",
        ])
    )
}

private extension ReassignedCatchBindingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
            // A conditional declaration can change which variable an assignment refers to.
            let conditional = node.body.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .poundIf }
            return conditional ? .skipChildren : .visitChildren
        }

        override func visitPost(_ node: SequenceExprSyntax) {
            guard let target = node.elements.first,
                  node.elements.dropFirst().first?.is(AssignmentExprSyntax.self) == true,
                  sequence(first: Syntax(node), next: \.parent).contains(where: { $0.is(CatchClauseSyntax.self) })
            else { return }
            check(target)
        }

        private func check(_ target: ExprSyntax) {
            if let tuple = target.as(TupleExprSyntax.self) {
                for element in tuple.elements {
                    check(element.expression)
                }
                return
            }
            guard let reference = target.as(DeclReferenceExprSyntax.self),
                  let identifier = Identifier(reference.baseName),
                  reference.refersToCaughtError(identifier) else { return }
            violations.append(reference.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension DeclReferenceExprSyntax {
    func refersToCaughtError(_ identifier: Identifier) -> Bool {
        for result in lookup(identifier) {
            if case .lookForMembers = result {
                return false
            }
            guard result.names.contains(where: { $0.identifier.name.utf8.elementsEqual(identifier.name.utf8) }) else {
                continue
            }
            guard let clause = result.scope.as(CatchClauseSyntax.self), !clause.catchItems.isEmpty else { return false }
            return clause.catchItems.allSatisfy { item in
                item.mutableCaughtError?.name.utf8.elementsEqual(identifier.name.utf8) == true
            }
        }
        return false
    }
}

private extension CatchItemSyntax {
    var mutableCaughtError: Identifier? {
        guard let binding = pattern?.as(ValueBindingPatternSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.var) else { return nil }
        if let name = binding.pattern.as(IdentifierPatternSyntax.self) {
            return Identifier(name.identifier)
        }
        guard let cast = binding.pattern.as(ExpressionPatternSyntax.self)?.expression.as(SequenceExprSyntax.self),
              cast.elements.count == 3, cast.elements.dropFirst().first?.is(UnresolvedAsExprSyntax.self) == true,
              cast.elements.last?.is(TypeExprSyntax.self) == true,
              let name = cast.elements.first?.as(PatternExprSyntax.self)?.pattern.as(IdentifierPatternSyntax.self)
        else { return nil }
        return Identifier(name.identifier)
    }
}
