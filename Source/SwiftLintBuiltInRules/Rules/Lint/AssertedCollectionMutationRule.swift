import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct AssertedCollectionMutationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "asserted_collection_mutation",
        name: "Asserted Collection Mutation",
        description: "Move this collection mutation outside the assertion so optimized builds also execute it",
        rationale: """
            Swift's assert takes a condition autoclosure. An optimized build skips evaluating it, including any
            insertion or removal that the rest of the program relies on. Perform the mutation first and assert on
            its result. The rule checks standard set, array and dictionary operations on an inout parameter or a
            variable subsequently returned or passed to another call in the same block.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ s: inout Set<Int>) { assert(s.contains(1)) }",
            "func f(_ s: inout Set<Int>) { let added = s.insert(1).inserted; assert(added) }",
            "func f(_ s: inout Set<Int>) { precondition(s.insert(1).inserted) }",
            "func f() { var s = Set<Int>(); assert(s.insert(1).inserted) }",
            "func f() { var a = [1]; assert(a.popLast() != nil); a = []; use(a) }",
            "func f(_ s: inout Set<Int>) {\n#if DEBUG\nassert(s.insert(1).inserted)\n#endif\n}",
            "func f(_ s: inout Cache) { assert(s.insert(1).inserted) }",
            "func f(_ s: inout Set<Int>) { assert(true || s.insert(1).inserted) }",
        ]),
        triggeringExamples: #examples([
            "func f(_ s: inout Set<Int>) { assert(s.↓insert(1).inserted) }",
            "func f() -> Set<Int> { var s = Set<Int>(); Swift.assert(s.↓insert(1).inserted); return s }",
            "var seen = Set<Int>(); assert(seen.↓insert(42).inserted); print(seen.contains(42))",
            "func f(_ a: inout [Int]) { assert(a.↓popLast() != nil) }",
            "func f(_ d: inout [Int: Int]) { assert(d.↓removeValue(forKey: 1) != nil) }",
        ])
    )
}

private extension AssertedCollectionMutationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: IfConfigDeclSyntax) -> SyntaxVisitorContinueKind {
            let mentionsDebug = node.clauses.contains { clause in
                clause.condition?.tokens(viewMode: .sourceAccurate).contains { $0.text == "DEBUG" } == true
            }
            return mentionsDebug ? .skipChildren : .visitChildren
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let assertion = node.assertName, let argument = node.arguments.first, argument.label == nil,
                  let mutation = argument.expression.collectionMutation,
                  let member = mutation.call.calledExpression.as(MemberAccessExprSyntax.self),
                  let reference = member.base?.as(DeclReferenceExprSyntax.self),
                  let collection = reference.observableCollection(after: node),
                  collection.recognizes(member.declName.baseName.text, arguments: mutation.call.arguments,
                                        checksInsertion: mutation.checksInsertion),
                  !node.root.shadows([assertion, collection.rawValue, member.declName.baseName.text]) else { return }
            violations.append(member.declName.positionAfterSkippingLeadingTrivia)
        }
    }
}

private enum CollectionKind: String {
    case array = "Array"
    case dictionary = "Dictionary"
    case set = "Set"

    func recognizes(_ method: String, arguments: LabeledExprListSyntax, checksInsertion: Bool) -> Bool {
        let labels = arguments.map { $0.label?.text }
        if checksInsertion {
            return self == .set && method == "insert" && labels == [nil]
        }
        switch (self, method) {
        case (.set, "remove"): return labels == [nil]
        case (.set, "update"): return labels == ["with"]
        case (.dictionary, "removeValue"): return labels == ["forKey"]
        case (.dictionary, "updateValue"): return labels == [nil, "forKey"]
        case (.array, "popLast"), (.set, "popFirst"), (.dictionary, "popFirst"): return labels.isEmpty
        default: return false
        }
    }

    init?(type: TypeSyntax) {
        if type.is(ArrayTypeSyntax.self) {
            self = .array
        } else if type.is(DictionaryTypeSyntax.self) {
            self = .dictionary
        } else if let identifier = type.as(IdentifierTypeSyntax.self) {
            self.init(rawValue: identifier.name.text)
        } else if let member = type.as(MemberTypeSyntax.self),
                  member.baseType.as(IdentifierTypeSyntax.self)?.name.text == "Swift" {
            self.init(rawValue: member.name.text)
        } else {
            return nil
        }
    }

    init?(initializer: ExprSyntax) {
        if initializer.is(ArrayExprSyntax.self) {
            self = .array
        } else if initializer.is(DictionaryExprSyntax.self) {
            self = .dictionary
        } else if let call = initializer.as(FunctionCallExprSyntax.self) {
            let specialization = call.calledExpression.as(GenericSpecializationExprSyntax.self)
            let callee = specialization?.expression ?? call.calledExpression
            if let name = callee.as(DeclReferenceExprSyntax.self)?.baseName.text {
                self.init(rawValue: name)
            } else if let member = callee.as(MemberAccessExprSyntax.self),
                      member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
                self.init(rawValue: member.declName.baseName.text)
            } else {
                return nil
            }
        } else {
            return nil
        }
    }
}

private extension FunctionCallExprSyntax {
    var assertName: String? {
        if calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "assert" {
            return "assert"
        }
        guard let member = calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "assert",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" else { return nil }
        return "Swift"
    }

    func isFollowedByRead(of name: String) -> Bool {
        guard let item = parent?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let index = list.index(of: item) else { return false }
        for next in list[list.index(after: index)...] {
            if let statement = next.item.as(ReturnStmtSyntax.self) {
                return statement.expression?.reads(name) == true
            }
            guard let call = next.item.as(FunctionCallExprSyntax.self), call.assertName == nil else { return false }
            if call.arguments.contains(where: { $0.expression.reads(name) }) {
                return true
            }
            if next.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == name }) {
                return false
            }
        }
        return false
    }
}

private extension ExprSyntax {
    var collectionMutation: (call: FunctionCallExprSyntax, checksInsertion: Bool)? {
        if let negation = `as`(PrefixOperatorExprSyntax.self), negation.operator.text == "!" {
            return negation.expression.collectionMutation
        }
        if let element = `as`(TupleExprSyntax.self)?.elements.onlyElement, element.label == nil {
            return element.expression.collectionMutation
        }
        if let member = `as`(MemberAccessExprSyntax.self), ["inserted", "0"].contains(member.declName.baseName.text),
           let call = member.base?.as(FunctionCallExprSyntax.self) {
            return (call, true)
        }
        guard let comparison = `as`(InfixOperatorExprSyntax.self),
              let operation = comparison.operator.as(BinaryOperatorExprSyntax.self),
              ["==", "!="].contains(operation.operator.text)
        else { return nil }
        let call: FunctionCallExprSyntax?
        if comparison.rightOperand.is(NilLiteralExprSyntax.self) {
            call = comparison.leftOperand.as(FunctionCallExprSyntax.self)
        } else if comparison.leftOperand.is(NilLiteralExprSyntax.self) {
            call = comparison.rightOperand.as(FunctionCallExprSyntax.self)
        } else {
            return nil
        }
        return call.map { ($0, false) }
    }

    func reads(_ name: String) -> Bool {
        if `as`(DeclReferenceExprSyntax.self)?.baseName.text == name {
            return true
        }
        let call = `as`(FunctionCallExprSyntax.self)
        guard let member = (call?.calledExpression ?? self).as(MemberAccessExprSyntax.self),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name else { return false }
        return (call == nil ? ["count", "isEmpty"] : ["contains"]).contains(member.declName.baseName.text)
    }
}

private extension DeclReferenceExprSyntax {
    func observableCollection(after assertion: FunctionCallExprSyntax) -> CollectionKind? {
        guard let identifier = Identifier(baseName) else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                if let parameter = names.first?.syntax.as(FunctionParameterSyntax.self), parameter.attributes.isEmpty,
                   let type = parameter.type.as(AttributedTypeSyntax.self), type.attributes.isEmpty,
                   type.specifiers.onlyElement?.as(SimpleTypeSpecifierSyntax.self)?.specifier.text == "inout" {
                    return CollectionKind(type: type.baseType)
                }
                guard let pattern = names.first?.syntax.as(IdentifierPatternSyntax.self),
                      assertion.isFollowedByRead(of: baseName.text) else { return nil }
                return pattern.parent?.as(PatternBindingSyntax.self)?.mutableCollection
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return observableFileVariable(after: assertion)
    }

    func observableFileVariable(after assertion: FunctionCallExprSyntax) -> CollectionKind? {
        guard let list = assertion.parent?.parent?.as(CodeBlockItemListSyntax.self),
              list.parent?.is(SourceFileSyntax.self) == true, assertion.isFollowedByRead(of: baseName.text)
        else { return nil }
        for item in list where item.position < assertion.position {
            guard let variable = item.item.as(VariableDeclSyntax.self) else { continue }
            for binding in variable.bindings where binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                == baseName.text {
                return binding.mutableCollection
            }
        }
        return nil
    }
}

private extension PatternBindingSyntax {
    var mutableCollection: CollectionKind? {
        guard accessorBlock == nil, let variable = parent?.parent?.as(VariableDeclSyntax.self),
              variable.attributes.isEmpty, variable.bindingSpecifier.tokenKind == .keyword(.var),
              variable.parent?.is(CodeBlockItemSyntax.self) == true else { return nil }
        if let type = typeAnnotation?.type {
            return CollectionKind(type: type)
        }
        return initializer.flatMap { CollectionKind(initializer: $0.value) }
    }
}

private extension Syntax {
    func shadows(_ names: [String]) -> Bool {
        let shadowable = Set(names + ["Swift"])
        return tokens(viewMode: .sourceAccurate).contains { token in
            guard shadowable.contains(String(token.text.filter { $0 != "`" })),
                  let parent = token.parent else { return false }
            if parent.asProtocol((any NamedDeclSyntax).self)?.name == token {
                return true
            }
            switch parent.as(SyntaxEnum.self) {
            case .identifierPattern, .genericParameter, .closureShorthandParameter: return true
            case let .functionParameter(parameter): return (parameter.secondName ?? parameter.firstName) == token
            case let .closureParameter(parameter): return (parameter.secondName ?? parameter.firstName) == token
            case let .closureCapture(capture): return capture.name == token
            case .importPathComponent:
                return parent.parent?.parent?.as(ImportDeclSyntax.self)?.path.first?.name.text != "Swift"
            default: return false
            }
        }
    }
}
