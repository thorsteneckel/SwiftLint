import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PreferTupleDestructuringRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_tuple_destructuring",
        name: "Prefer Tuple Destructuring",
        description: "Use a tuple pattern when consecutive local constants name every element of the same tuple",
        rationale: """
            A single declaration such as `let (width, height) = size` shows how the component names relate. The
            rule requires an immutable local tuple with known arity, unnamed elements, and a complete sequence of
            positional accesses in element order. It preserves named-field access and avoids repeated evaluations
            of calls or computed properties.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ p: (Int, Int)) { let (width, height) = p }",
            "func f(_ p: (x: Int, y: Int)) { let width = p.x; let height = p.y }",
            "func f(_ p: (Int, Int, Int)) { let width = p.0; let height = p.1 }",
            "func f(_ p: (Int, Int)) { let height = p.1; let width = p.0 }",
            "func f(_ p: (Int, Int)) { let a = p.0; use(a); let b = p.1 }",
            "func f(_ p: (Int, Int)) { let a: Int? = p.0; let b = p.1 }",
            "func f(_ a: [Int]) { let x = a[0]; let y = a[1] }",
            "func f() { let x = makePair().0; let y = makePair().1 }",
            "func f() { var p = (1, 2); let a = p.0; let b = p.1 }",
            "func f(@Wrapper _ p: (Int, Int)) { let a = p.0; let b = p.1 }",
            "func f(_ p: (x: Int, y: Int)) { let a = p.0; let b = p.1 }",
            "func f(_ p: (Int, Int), _ q: (Int, Int)) { let a = p.0; let b = q.1 }",
        ]),
        triggeringExamples: #examples([
            "func f(_ p: (Int, Int)) { ↓let width = p.0; let height = p.1 }",
            "func f() { let p = (1, 2, 3); ↓let x = p.0; let y = p.1; let z = p.2 }",
        ])
    )
}

private extension PreferTupleDestructuringRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard node.parent?.is(SourceFileSyntax.self) == false else { return }
            var first: TupleProjection?
            var names = Set<Identifier>()
            for item in node {
                guard let variable = item.item.as(VariableDeclSyntax.self), let next = TupleProjection(variable) else {
                    first = nil
                    continue
                }
                if next.index == 0 {
                    first = next
                    names = [next.name]
                    continue
                }
                guard let start = first, next.source == start.source, next.index == names.count,
                      names.insert(next.name).inserted else {
                    first = nil
                    continue
                }
                if names.count == start.arity {
                    violations.append(start.position)
                    first = nil
                }
            }
        }
    }
}

private struct TupleProjection {
    let source: SyntaxIdentifier
    let arity: Int
    let index: Int
    let name: Identifier
    let position: AbsolutePosition

    init?(_ variable: VariableDeclSyntax) {
        guard variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
              variable.modifiers.isEmpty, let binding = variable.bindings.onlyElement,
              binding.typeAnnotation == nil, binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self).flatMap({ Identifier($0.identifier) }),
              let member = binding.initializer?.value.as(MemberAccessExprSyntax.self),
              let index = Int(member.declName.baseName.text),
              let reference = member.base?.as(DeclReferenceExprSyntax.self),
              let declaration = reference.resolvedTuple, let arity = declaration.arity, arity >= 2 else { return nil }
        self.source = declaration.id
        self.arity = arity
        self.index = index
        self.name = name
        position = variable.bindingSpecifier.positionAfterSkippingLeadingTrivia
    }
}

private extension DeclReferenceExprSyntax {
    var resolvedTuple: Syntax? {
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

private extension Syntax {
    var arity: Int? {
        if let parameter = `as`(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty ? parameter.type.unlabeledTupleArity : nil
        }
        guard let pattern = `as`(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
              variable.parent?.is(CodeBlockItemSyntax.self) == true else { return nil }
        if let annotation = binding.typeAnnotation {
            return annotation.type.unlabeledTupleArity
        }
        guard let tuple = binding.initializer?.value.as(TupleExprSyntax.self),
              tuple.elements.allSatisfy({ $0.label == nil && !$0.expression.is(PackExpansionExprSyntax.self) })
        else { return nil }
        return tuple.elements.count
    }
}

private extension TypeSyntax {
    var unlabeledTupleArity: Int? {
        guard let tuple = `as`(TupleTypeSyntax.self),
              tuple.elements.allSatisfy({ $0.firstName == nil && !$0.type.is(PackExpansionTypeSyntax.self) })
        else { return nil }
        return tuple.elements.count
    }
}
