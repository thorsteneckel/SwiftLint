import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CollidingDictionaryKeyTransformationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "colliding_dictionary_key_transformation",
        name: "Colliding Dictionary Key Transformation",
        description: "Handle keys made equal by the case conversion before creating the dictionary",
        rationale: """
            Dictionary(uniqueKeysWithValues:) requires unique keys and traps when two input pairs have the same key.
            When mapping a literal array of strings or the keys of a literal dictionary, changing their case can merge
            distinct spellings. The rule checks direct lowercased() or uppercased() calls on ASCII string literals
            in the expression or in a constant with an inferred literal initializer.
            Choose whether collisions should be rejected or how their values should be combined.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"Dictionary(uniqueKeysWithValues: ["a", "b"].map { ($0.lowercased(), $0) })"#,
            #"Dictionary(["A", "a"].map { ($0.lowercased(), $0) }, uniquingKeysWith: +)"#,
            #"Dictionary(uniqueKeysWithValues: keys.map { ($0.lowercased(), $0) })"#,
            #"Dictionary(uniqueKeysWithValues: ["A", "a"].map { ($0, $0.lowercased()) })"#,
            #"func f() { var x = ["a","A"]; _ = Dictionary(uniqueKeysWithValues: x.map { ($0.lowercased(), 1) }) }"#,
            #"Dictionary(uniqueKeysWithValues: ["a", dynamic, "A"].map { ($0.lowercased(), 1) })"#,
            #"Dictionary(uniqueKeysWithValues: ["a", "A"].map { (outer.lowercased(), $0) })"#,
            #"Dictionary(uniqueKeysWithValues: ["a","A"].map { ($0.lowercased(with: locale), 1) })"#,
            #"Other.Dictionary(uniqueKeysWithValues: ["A", "a"].map { ($0.uppercased(), 1) })"#,
            #"Dictionary(uniqueKeysWithValues: ["A": "a", "a": "b"].map { ($0.value.lowercased(), $0.key) })"#,
        ]),
        triggeringExamples: #examples([
            #"Dictionary(uniqueKeysWithValues: ["A", "a"].map { ($0.↓lowercased(), $0) })"#,
            #"let keys = ["A","a"]; let d = Dictionary(uniqueKeysWithValues: keys.map { ($0.↓lowercased(), 1) })"#,
            #"[String: Int](uniqueKeysWithValues: ["a", "A"].map { ($0.↓lowercased(), 1) })"#,
            #"Swift.Dictionary(uniqueKeysWithValues: ["A": 1, "a": 2].map { k, v in (k.↓uppercased(), v) })"#,
            #"Dictionary(uniqueKeysWithValues: ["Swift": 1, "SWIFT": 2].map { ($0.key.↓lowercased(), $0.value) })"#,
        ])
    )
}

private extension CollidingDictionaryKeyTransformationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let argument = node.arguments.onlyElement, argument.label?.text == "uniqueKeysWithValues",
                  node.trailingClosure == nil, let map = argument.expression.as(FunctionCallExprSyntax.self),
                  let member = map.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "map", let source = member.base?.literalSource,
                  let closure = map.mappingClosure,
                  let conversion = closure.keyConversion, let receiver = conversion.base,
                  let keys = source.inputKeys(for: receiver, in: closure),
                  keys.haveCaseCollision, node.callsStandardDictionary(conversion: conversion.declName.baseName.text)
            else { return }
            violations.append(conversion.declName.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension FunctionCallExprSyntax {
    var mappingClosure: ClosureExprSyntax? {
        guard additionalTrailingClosures.isEmpty else { return nil }
        if arguments.isEmpty {
            return trailingClosure
        }
        guard trailingClosure == nil, let argument = arguments.onlyElement, argument.label == nil else { return nil }
        return argument.expression.as(ClosureExprSyntax.self)
    }

    func callsStandardDictionary(conversion: String) -> Bool {
        guard let name = calledExpression.dictionaryConstructorName else { return false }
        let shadowable = [
            name,
            "String",
            "StringLiteralType",
            "ArrayLiteralType",
            "DictionaryLiteralType",
            "map",
            conversion,
        ]
        return !root.tokens(viewMode: .sourceAccurate).contains { token in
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

private extension ClosureExprSyntax {
    var keyConversion: MemberAccessExprSyntax? {
        guard signature?.capture == nil, let item = statements.onlyElement?.item else { return nil }
        let expression = item.as(ReturnStmtSyntax.self)?.expression ?? item.as(ExprSyntax.self)
        guard let tuple = expression?.as(TupleExprSyntax.self), tuple.elements.count == 2,
              let call = tuple.elements.first?.expression.as(FunctionCallExprSyntax.self),
              call.arguments.isEmpty, call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              ["lowercased", "uppercased"].contains(member.declName.baseName.text) else { return nil }
        return member
    }

    var inputNames: [String]? {
        guard let signature else { return ["$0"] }
        return signature.parameterClause?.as(ClosureShorthandParameterListSyntax.self)?.map(\.name.text)
    }
}

private extension ExprSyntax {
    var dictionaryConstructorName: String? {
        if let member = `as`(MemberAccessExprSyntax.self) {
            if member.declName.baseName.text == "init" {
                return member.base?.dictionaryConstructorName
            }
            if member.declName.baseName.text == "Dictionary",
               member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
                return "Swift"
            }
        }
        if `as`(DeclReferenceExprSyntax.self)?.baseName.text == "Dictionary" {
            return "Dictionary"
        }
        if let specialization = `as`(GenericSpecializationExprSyntax.self),
           specialization.genericArgumentClause.arguments.count == 2,
           specialization.genericArgumentClause.arguments.first?.argument.as(IdentifierTypeSyntax.self)?.name.text
                == "String" {
            return specialization.expression.dictionaryConstructorName
        }
        if let dictionary = `as`(DictionaryExprSyntax.self), case let .elements(pairs) = dictionary.content,
           pairs.onlyElement?.key.as(DeclReferenceExprSyntax.self)?.baseName.text == "String" {
            return "String"
        }
        return nil
    }

    var literalSource: ExprSyntax? {
        guard let reference = `as`(DeclReferenceExprSyntax.self) else { return self }
        guard let identifier = Identifier(reference.baseName) else { return nil }
        for result in reference.lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                return names.first?.syntax.as(IdentifierPatternSyntax.self)?.parent?
                    .as(PatternBindingSyntax.self)?.inferredConstantLiteral
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        guard let file = root.as(SourceFileSyntax.self) else { return nil }
        for item in file.statements where item.position < reference.position {
            guard let variable = item.item.as(VariableDeclSyntax.self) else { continue }
            for binding in variable.bindings where binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text
                == reference.baseName.text {
                return binding.inferredConstantLiteral
            }
        }
        return nil
    }

    func inputKeys(for receiver: ExprSyntax, in closure: ClosureExprSyntax) -> [ExprSyntax]? {
        guard let names = closure.inputNames, let first = names.first else { return nil }
        if let array = `as`(ArrayExprSyntax.self), names.count == 1,
           receiver.as(DeclReferenceExprSyntax.self)?.baseName.text == first {
            return array.elements.map(\.expression)
        }
        guard let dictionary = `as`(DictionaryExprSyntax.self), case let .elements(pairs) = dictionary.content
        else { return nil }
        let splitsPair = names.count == 2 || (closure.signature == nil &&
            closure.statements.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .dollarIdentifier("$1") })
        if splitsPair,
           receiver.as(DeclReferenceExprSyntax.self)?.baseName.text == first {
            return pairs.map(\.key)
        }
        guard names.count == 1, let member = receiver.as(MemberAccessExprSyntax.self),
              ["key", "0"].contains(member.declName.baseName.text),
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == first else { return nil }
        return pairs.map(\.key)
    }
}

private extension PatternBindingSyntax {
    var inferredConstantLiteral: ExprSyntax? {
        guard typeAnnotation == nil, accessorBlock == nil, let variable = parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
              variable.parent?.is(CodeBlockItemSyntax.self) == true else { return nil }
        return initializer?.value
    }
}

private extension [ExprSyntax] {
    var haveCaseCollision: Bool {
        let strings = compactMap { $0.as(StringLiteralExprSyntax.self)?.representedLiteralValue }
        guard strings.count == count, strings.allSatisfy({ $0.utf8.allSatisfy { $0 < 128 } }) else { return false }
        let distinct = Set(strings)
        return Set(distinct.map { $0.lowercased() }).count < distinct.count
    }
}
