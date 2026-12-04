import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct DiscardedLoopVariableAssignmentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "discarded_loop_variable_assignment",
        name: "Discarded Loop Variable Assignment",
        description: "The final assignment to this loop variable leaves the collection element unchanged",
        rationale: """
            A for-var iteration introduces a new local binding for each element. Reassigning this binding immediately
            before the next iteration discards the assigned value. If the collection should change, use its mutation
            API. Using a normalized local value before the iteration ends is valid.

            This check recognizes direct assignments and integer addition or subtraction assignments on array elements.
            It skips loop variables used in calls, captures or deferred work that could observe their final value.
            The compiler already diagnoses an iteration variable that is only written and never read.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "for var x in values { x = normalize(x); store(x) }",
            "for var x in values { var x = 1; x = 2 }",
            "for item in items { item.name = name }",
            "for i in items.indices { items[i] = replacement }",
            "for var x in values { defer { log(x) }; x = 0 }",
            "for var x in values { keep { x }; x = 0 }",
            "for var x in values { acceptAutoclosure(x); x = 0 }",
            "for var x in values { x += delta }",
            "for var x in values { x = replacement }",
            "for var x in values { x = x }",
            "for var x in values { func read() -> Int { x }; keep(read); x = x + 1 }",
            "struct Int {}; func f(_ a: [Int]) { for var x in a { x += 2 } }",
        ]),
        triggeringExamples: #examples([
            "for var item in items { ↓item = item + 1 }",
            "for var x in values { if x == 0 { continue }; ↓x = replacement }",
            "for var x in [1, 2, 3] { ↓x += 1 }",
            "func f(_ a: [Int]) { for var x in a { ↓x -= 1 } }",
            "for var x in values { for var x in others { ↓x = x + 1 }; ↓x = x + 2 }",
        ])
    )
}

private extension DiscardedLoopVariableAssignmentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ForStmtSyntax) {
            guard let binding = node.pattern.as(ValueBindingPatternSyntax.self),
                  binding.bindingSpecifier.tokenKind == .keyword(.var),
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  let assignment = node.body.statements.last?.item.as(InfixOperatorExprSyntax.self),
                  let reference = assignment.leftOperand.as(DeclReferenceExprSyntax.self),
                  reference.resolvedDeclaration?.id == pattern.id,
                  assignment.rightOperand.as(DeclReferenceExprSyntax.self)?.resolvedDeclaration?.id != pattern.id,
                  (assignment.operator.is(AssignmentExprSyntax.self) && wasRead(pattern, in: node)) ||
                    isIntegerUpdate(assignment, in: node),
                  !couldEscape(in: Syntax(node), identifier: pattern.identifier) else { return }
            violations.append(reference.positionAfterSkippingLeadingTrivia)
        }

        private func wasRead(_ pattern: IdentifierPatternSyntax, in loop: ForStmtSyntax) -> Bool {
            loop.tokens(viewMode: .sourceAccurate).contains { token in
                guard Identifier(token) == Identifier(pattern.identifier),
                      let reference = token.parent?.as(DeclReferenceExprSyntax.self),
                      reference.resolvedDeclaration?.id == pattern.id else { return false }
                if let assignment = reference.parent?.as(InfixOperatorExprSyntax.self),
                   assignment.operator.is(AssignmentExprSyntax.self), assignment.leftOperand.id == reference.id {
                    return false
                }
                return true
            }
        }

        private func isIntegerUpdate(_ assignment: InfixOperatorExprSyntax, in loop: ForStmtSyntax) -> Bool {
            guard let operation = assignment.operator.as(BinaryOperatorExprSyntax.self)?.operator.text,
                  operation == "+=" || operation == "-=",
                  assignment.rightOperand.is(IntegerLiteralExprSyntax.self) else { return false }
            if let array = loop.sequence.as(ArrayExprSyntax.self) {
                return !array.elements.isEmpty && array.elements.allSatisfy {
                    $0.expression.is(IntegerLiteralExprSyntax.self)
                }
            }
            guard let reference = loop.sequence.as(DeclReferenceExprSyntax.self),
                  let sequence = reference.resolvedDeclaration else { return false }
            let type = sequence.as(FunctionParameterSyntax.self)?.type ??
                sequence.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self)?.typeAnnotation?.type
            guard let element = type?.as(ArrayTypeSyntax.self)?.element.as(IdentifierTypeSyntax.self),
                  element.genericArgumentClause == nil else { return false }
            let names = ["Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64"]
            guard names.contains(element.name.text) else { return false }
            return !element.root.tokens(viewMode: .sourceAccurate).contains { token in
                token.text == element.name.text &&
                    (token.parent?.asProtocol((any NamedDeclSyntax).self)?.name == token ||
                        token.parent?.is(GenericParameterSyntax.self) == true)
            }
        }

        private func couldEscape(in node: Syntax, identifier: TokenSyntax) -> Bool {
            if node.is(ClosureExprSyntax.self) || node.is(DeferStmtSyntax.self) || node.is(FunctionDeclSyntax.self) ||
                node.is(FunctionCallExprSyntax.self) || node.is(InOutExprSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(AccessorBlockSyntax.self) {
                return node.tokens(viewMode: .sourceAccurate).contains { token in
                    token.parent?.is(DeclReferenceExprSyntax.self) == true &&
                        Identifier(token) == Identifier(identifier)
                }
            }
            return node.children(viewMode: .sourceAccurate).contains { couldEscape(in: $0, identifier: identifier) }
        }
    }
}

private extension DeclReferenceExprSyntax {
    var resolvedDeclaration: Syntax? {
        guard let identifier = Identifier(baseName) else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax) }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}
