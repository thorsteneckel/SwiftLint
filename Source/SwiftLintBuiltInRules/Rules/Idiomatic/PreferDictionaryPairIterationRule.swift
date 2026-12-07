import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PreferDictionaryPairIterationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_dictionary_pair_iteration",
        name: "Prefer Dictionary Pair Iteration",
        description: "Iterate over the dictionary's key-value pairs to obtain both values together",
        rationale: """
            A dictionary supplies both parts of each entry in the same iteration. Use them directly when zipping
            the keys and values of one immutable dictionary, or when iterating its keys and immediately unwrapping
            its lookup for the same key. If stored values are optional, pair iteration preserves that optionality.

            The rule recognizes Swift.zip and an unqualified zip explicitly imported from Swift. It checks dictionary
            parameters and local constants with dictionary type syntax or dictionary literal initializers.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ d: [Int: Int]) { for (k, v) in d { use(k, v) } }",
            "func f(_ d: [Int: Int], _ e: [Int: Int]) { for (k, v) in Swift.zip(d.keys, e.values) {} }",
            "func f(_ d: [Int: Int]) { for (v, k) in Swift.zip(d.values, d.keys) {} }",
            "func f(_ d: [Int: Int]) { for k in d.keys { store(d[k]) } }",
            "func f(_ d: [Int: Int]) { for k in d.keys { let k = 0; use(d[k]!) } }",
            "func f(_ d: [Int: Int]) { for k in d.keys { let d = [0: 0]; use(d[k]!) } }",
            "func f(_ d: inout [Int: Int]) { for k in d.keys { use(d[k]!) } }",
            "func f(_ d: Store) { for k in d.keys { use(d[k]!) } }",
            "func f(@Wrapper _ d: [Int: Int]) { for k in d.keys { use(d[k]!) } }",
            "func f(_ d: [Int: Int]) { for (k, v) in zip(d.keys, d.values) {} }",
            "func f(_ d: [Int: Int]) { for pair in Swift.zip(d.keys, d.values) { use(pair) } }",
            "func f(_ d: [Int: Int]) { for var k in d.keys { k = next(); use(d[k]!) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ d: [Int: Int]) { for (k, v) in ↓Swift.zip(d.keys, d.values) { use(k, v) } }",
            "func f(_ d: [Int: Int?]) { for k in d.keys { if let v = ↓d[k] { use(k, v) } } }",
            "func f() { let d = [1: 2]; for k in d.keys { use(k, ↓d[k]!) } }",
            "import func Swift.zip\nfunc f(_ d: [Int: Int]) { for (k, v) in ↓zip(d.keys, d.values) {} }",
        ])
    )
}

private extension PreferDictionaryPairIterationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ForStmtSyntax) {
            guard let call = node.dictionaryPairZipCandidate, call.isStandardZip else { return }
            violations.append(call.positionAfterSkippingLeadingTrivia)
        }

        override func visitPost(_ node: SubscriptCallExprSyntax) {
            guard node.isUnwrappedLookup, let item = node.arguments.onlyElement, item.label == nil,
                  let reference = item.expression.as(DeclReferenceExprSyntax.self),
                  let key = reference.dictionaryIterationDeclaration?.as(IdentifierPatternSyntax.self),
                  let loop = key.parent?.as(ForStmtSyntax.self),
                  let dictionary = loop.sequence.dictionaryForView(named: "keys"),
                  let receiver = node.calledExpression.as(DeclReferenceExprSyntax.self),
                  receiver.dictionaryIterationDeclaration?.id == dictionary.id else { return }
            violations.append(node.positionAfterSkippingLeadingTrivia)
        }
    }
}

extension FunctionCallExprSyntax {
    var isStandardZip: Bool {
        if let member = calledExpression.as(MemberAccessExprSyntax.self),
           member.declName.baseName.text == "zip",
           let module = member.base?.as(DeclReferenceExprSyntax.self), module.baseName.text == "Swift" {
            return !root.shadows("Swift")
        }
        guard calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "zip",
              !root.shadows("zip"), let file = root.as(SourceFileSyntax.self) else { return false }
        let imports = file.statements.compactMap { $0.item.as(ImportDeclSyntax.self) }.filter {
            $0.importKindSpecifier?.tokenKind == .keyword(.func) && $0.path.last?.name.text == "zip"
        }
        return !imports.isEmpty && imports.allSatisfy { $0.path.map(\.name.text) == ["Swift", "zip"] }
    }
}

private extension Syntax {
    func shadows(_ name: String) -> Bool {
        tokens(viewMode: .sourceAccurate).contains { token in
            guard token.text == name || token.text == "`\(name)`", let parent = token.parent else { return false }
            if parent.asProtocol((any NamedDeclSyntax).self)?.name == token {
                return true
            }
            switch parent.as(SyntaxEnum.self) {
            case .identifierPattern, .closureShorthandParameter, .genericParameter: return true
            case let .functionParameter(parameter): return (parameter.secondName ?? parameter.firstName) == token
            case let .closureParameter(parameter): return (parameter.secondName ?? parameter.firstName) == token
            case let .closureCapture(capture): return capture.name == token
            default: return false
            }
        }
    }
}

private extension SubscriptCallExprSyntax {
    var isUnwrappedLookup: Bool {
        parent?.is(ForceUnwrapExprSyntax.self) == true ||
            parent?.as(InitializerClauseSyntax.self)?.parent?.is(OptionalBindingConditionSyntax.self) == true
    }
}

private extension ExprSyntax {
    func dictionaryForView(named name: String) -> Syntax? {
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.baseName.text == name,
              let reference = member.base?.as(DeclReferenceExprSyntax.self),
              let declaration = reference.dictionaryIterationDeclaration else { return nil }
        if let parameter = declaration.as(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && parameter.type.is(DictionaryTypeSyntax.self) ? declaration : nil
        }
        guard let pattern = declaration.as(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
              variable.parent?.is(CodeBlockItemSyntax.self) == true else { return nil }
        if let type = binding.typeAnnotation?.type {
            return type.is(DictionaryTypeSyntax.self) ? declaration : nil
        }
        return binding.initializer?.value.is(DictionaryExprSyntax.self) == true ? declaration : nil
    }
}

extension DeclReferenceExprSyntax {
    var dictionaryIterationDeclaration: Syntax? {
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

extension ForStmtSyntax {
    var dictionaryPairZipCandidate: FunctionCallExprSyntax? {
        guard pattern.as(TuplePatternSyntax.self)?.elements.count == 2,
              let call = sequence.as(FunctionCallExprSyntax.self),
              call.arguments.count == 2, call.arguments.allSatisfy({ $0.label == nil }),
              let keys = call.arguments.first?.expression.dictionaryForView(named: "keys"),
              let values = call.arguments.last?.expression.dictionaryForView(named: "values"),
              keys.id == values.id else { return nil }
        return call
    }
}
