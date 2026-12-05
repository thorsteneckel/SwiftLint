import SwiftLexicalLookup
import SwiftLintCore
import SwiftOperators
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct ParameterMemberMutationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "parameter_member_mutation",
        name: "Parameter Member Mutation",
        description: "Avoid writes through a parameter unless it is declared `inout`",
        rationale: """
            Assigning to a property or subscript of a reference received as a parameter can change state visible to
            the caller. Enable this rule for APIs that treat inputs as read-only. It checks assignment, standard
            compound assignment, and explicit `&` access. Closure parameters require an explicit type because an
            inferred parameter may be `inout`. An unannotated local `let` alias is also checked if its initializer is a
            parameter of a class identifiable in the same file. Calls and unresolved types require further analysis.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func greet(_ person: Person) { print(person.name) }",
            "func rename(_ person: inout Person) { person.name = name }",
            "func edit(_ person: Person) { let person = Person(); person.name = name }",
            "func copy(_ person: Person) { destination.name = person.name }",
            "func compare(_ person: Person) -> Bool { person.count >= 1 }",
            "let totals = values.reduce(into: Counts()) { counts, _ in counts.total += 1 }",
            "func save(_ person: Person) { store[person.id] = person }",
            "func accept(_ person: Person) { person.makeCopy().name = name }",
            "func edit(_ person: Person) { withCopy { [copy = person] in copy.name = name } }",
        ]),
        triggeringExamples: #examples([
            "func rename(_ person: Person) { ↓person.name = name }",
            "final class User { var name = \"\" }; func edit(_ u: User) { let alias = u; ↓alias.name = \"A\" }",
            "func increment(counter value: Counter) { ↓value.count += 1 }",
            "func update(_ person: Person?) { ↓person?.addresses[0].city = city }",
            "func update(_ items: Store) { ↓items[key] = value }",
            "func swapNames(_ person: Person) { swap(&↓person.firstName, &↓person.lastName) }",
            "func assign(_ person: Person) { (↓person.name, ↓person.age) = record }",
            "func schedule(_ person: Person) { run { ↓person.name = name } }",
            "let update = { (person: Person) in ↓person.name = name }",
        ])
    )
}

private extension ParameterMemberMutationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var fileClasses = Set<Identifier>()

        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            fileClasses = Set(node.statements.compactMap { item in
                item.item.as(ClassDeclSyntax.self).flatMap { Identifier($0.name) }
            })
            return .visitChildren
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if node.operator.is(AssignmentExprSyntax.self) {
                checkWrite(to: node.leftOperand)
            } else if let binary = node.operator.as(BinaryOperatorExprSyntax.self),
                      OperatorTable.standardOperators.infixOperator(named: binary.operator.text)?.precedenceGroup
                        == "AssignmentPrecedence" {
                checkWrite(to: node.leftOperand)
            }
        }

        override func visitPost(_ node: InOutExprSyntax) {
            checkWrite(to: node.expression)
        }

        private func checkWrite(to expression: ExprSyntax) {
            if let tuple = expression.as(TupleExprSyntax.self) {
                for element in tuple.elements {
                    checkWrite(to: element.expression)
                }
            } else if let base = expression.as(MemberAccessExprSyntax.self)?.base ??
                        expression.as(SubscriptCallExprSyntax.self)?.calledExpression,
                      let parameter = base.rootReference, parameter.isReadOnlyInput(fileClasses: fileClasses) {
                violations.append(parameter.positionAfterSkippingLeadingTrivia)
            }
        }
    }
}

private extension ExprSyntax {
    var rootReference: DeclReferenceExprSyntax? {
        switch `as`(ExprSyntaxEnum.self) {
        case let .declReferenceExpr(reference): reference
        case let .memberAccessExpr(member): member.base?.rootReference
        case let .subscriptCallExpr(subscriptCall): subscriptCall.calledExpression.rootReference
        case let .optionalChainingExpr(chain): chain.expression.rootReference
        case let .forceUnwrapExpr(unwrap): unwrap.expression.rootReference
        case let .tupleExpr(tuple): tuple.elements.onlyElement?.expression.rootReference
        default: nil
        }
    }
}

private extension DeclReferenceExprSyntax {
    func isReadOnlyInput(fileClasses: Set<Identifier>) -> Bool {
        switch declaration?.as(SyntaxEnum.self) {
        case let .functionParameter(parameter): return !parameter.type.hasInOutSpecifier
        case let .closureParameter(parameter): return parameter.type?.hasInOutSpecifier == false
        case let .identifierPattern(pattern):
            guard let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.typeAnnotation == nil,
                  binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                  variable.bindingSpecifier.tokenKind == .keyword(.let), variable.modifiers.isEmpty,
                  variable.attributes.isEmpty, variable.bindings.count == 1,
                  variable.parent?.is(CodeBlockItemSyntax.self) == true,
                  let source = binding.initializer?.value.as(DeclReferenceExprSyntax.self),
                  let type = source.plainParameterType?.as(IdentifierTypeSyntax.self) else { return false }
            return type.identifiesClass(in: fileClasses)
        default: return false
        }
    }

    private var plainParameterType: TypeSyntax? {
        switch declaration?.as(SyntaxEnum.self) {
        case let .functionParameter(parameter) where parameter.attributes.isEmpty: parameter.type
        case let .closureParameter(parameter) where parameter.attributes.isEmpty: parameter.type
        default: nil
        }
    }

    private var declaration: Syntax? {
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

private extension IdentifierTypeSyntax {
    func identifiesClass(in fileClasses: Set<Identifier>) -> Bool {
        guard genericArgumentClause == nil, let identifier = Identifier(name) else { return false }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax).is(ClassDeclSyntax.self) } == true
            case .lookForImplicitClosureParameters: continue
            default: return false
            }
        }
        return fileClasses.contains(identifier)
    }
}

private extension TypeSyntax {
    var hasInOutSpecifier: Bool {
        `as`(AttributedTypeSyntax.self)?.specifiers.contains {
            $0.as(SimpleTypeSpecifierSyntax.self)?.specifier.tokenKind == .keyword(.inout)
        } == true
    }
}
