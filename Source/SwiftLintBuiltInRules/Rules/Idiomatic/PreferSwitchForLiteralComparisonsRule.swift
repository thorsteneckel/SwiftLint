import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct PreferSwitchForLiteralComparisonsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_switch_for_literal_comparisons",
        name: "Prefer Switch for Literal Comparisons",
        description: "Prefer a switch when an if chain compares one immutable local value to three or more literals",
        rationale: """
            A switch can express the alternatives together and evaluate the subject once. This rule recognizes ordinary
            integer and String parameters and local constants, with a different decimal integer or static string
            literal in every comparison. Computed properties, mutable bindings and calls can change between tests.
            Review custom operators before converting the chain. For a chain without a final else, use a default
            case that does nothing.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ x: Int) { if x == 1 {} else if x == 2 {} }",
            "func f(_ x: Int, _ y: Int) { if x == 1 {} else if y == 2 {} else if x == 3 {} }",
            "func f(_ x: Int) { if x == 1 {} else if x == 2 && ready {} else if x == 3 {} }",
            "func f() { if read() == 1 {} else if read() == 2 {} else if read() == 3 {} }",
            "func f() { var x = 0; if x == 1 {} else if x == 2 {} else if x == 3 {} }",
            "func f(_ x: Code) { if x == 1 {} else if x == 2 {} else if x == 3 {} }",
            "struct Int {}; func f(_ x: Int) { if x == 1 {} else if x == 2 {} else if x == 3 {} }",
            "func f(_ x: inout Int) { if x == 1 {} else if x == 2 {} else if x == 3 {} }",
            "struct C { struct Int {}; func f(_ x: Int) { if x == 1 {} else if x == 2 {} else if x == 3 {} } }",
            "func f(_ x: Int) { if x == 1 {} else if x == 01 {} else if x == 3 {} }",
        ]),
        triggeringExamples: #examples([
            "func f(_ x: Int) { ↓if x == 1 {} else if 2 == x {} else if x == 3 {} }",
            "struct C { func f(_ x: Int) { ↓if x == 1 {} else if x == 2 {} else if x == 3 {} } }",
            #"func f() { let x = "a"; ↓if x == "a" {} else if x == "b" {} else if x == "c" {} else {} }"#,
        ])
    )
}

private extension PreferSwitchForLiteralComparisonsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfExprSyntax) {
            guard node.parent?.is(IfExprSyntax.self) == false,
                  case let .ifExpr(second) = node.elseBody, case .ifExpr = second.elseBody,
                  let first = node.literalComparison else { return }
            var literals: Set = [first.literal]
            var alternative = node.elseBody
            while case let .ifExpr(next) = alternative {
                guard let comparison = next.literalComparison, comparison.binding == first.binding,
                      literals.insert(comparison.literal).inserted else { return }
                alternative = next.elseBody
            }
            violations.append(node.ifKeyword.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension IfExprSyntax {
    var literalComparison: (binding: SyntaxIdentifier, literal: ComparedLiteral)? {
        guard let comparison = conditions.onlyElement?.condition.as(InfixOperatorExprSyntax.self),
              comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "==" else { return nil }
        let left = comparison.leftOperand
        let right = comparison.rightOperand
        let pair = left.as(DeclReferenceExprSyntax.self).map { ($0, right) }
            ?? right.as(DeclReferenceExprSyntax.self).map { ($0, left) }
        guard let (reference, expression) = pair, let literal = ComparedLiteral(expression),
              let declaration = reference.localDeclaration else { return nil }
        if let parameter = declaration.as(FunctionParameterSyntax.self), literal.matches(parameter.type) {
            return (parameter.id, literal)
        }
        guard let pattern = declaration.as(IdentifierPatternSyntax.self),
              let binding = pattern.parent?.as(PatternBindingSyntax.self), binding.accessorBlock == nil,
              let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
              variable.bindingSpecifier.tokenKind == .keyword(.let),
              let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
              scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) || scope.is(SwitchCaseSyntax.self)
        else { return nil }
        if let type = binding.typeAnnotation?.type {
            return literal.matches(type) ? (pattern.id, literal) : nil
        }
        guard let value = binding.initializer?.value, let initial = ComparedLiteral(value),
              initial.isInteger == literal.isInteger else { return nil }
        return (pattern.id, literal)
    }
}

private extension DeclReferenceExprSyntax {
    var localDeclaration: Syntax? {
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

private enum ComparedLiteral: Hashable {
    case integer(UInt64)
    case string(String)

    init?(_ expression: ExprSyntax) {
        if let digits = expression.as(IntegerLiteralExprSyntax.self)?.literal.text,
           let value = UInt64(digits.filter { $0 != "_" }) {
            self = .integer(value)
        } else if let value = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            self = .string(value)
        } else {
            return nil
        }
    }

    var isInteger: Bool {
        if case .integer = self {
            return true
        }
        return false
    }

    func matches(_ type: TypeSyntax) -> Bool {
        let name: String
        if let simple = type.as(IdentifierTypeSyntax.self), simple.isUnshadowedName {
            name = simple.name.text
        } else if let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
                  let module = member.baseType.as(IdentifierTypeSyntax.self),
                  module.name.text == "Swift", module.isUnshadowedName {
            name = member.name.text
        } else {
            return false
        }
        if isInteger {
            return ["Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64"]
                .contains(name)
        }
        return name == "String"
    }
}

private extension IdentifierTypeSyntax {
    var isUnshadowedName: Bool {
        guard genericArgumentClause == nil, let identifier = Identifier(name),
              let file = root.as(SourceFileSyntax.self) else { return false }
        // SwiftLexicalLookup leaves top-level declarations to the client.
        if file.statements.contains(where: {
            $0.item.asProtocol((any NamedDeclSyntax).self).map { Identifier($0.name) == identifier } == true
        }) {
            return false
        }
        return lookup(identifier).allSatisfy { result in
            switch result {
            case .lookForImplicitClosureParameters: return true
            case let .lookForMembers(scope):
                guard let group = scope.asProtocol((any DeclGroupSyntax).self),
                      group.inheritanceClause == nil else { return false }
                return !group.memberBlock.members.contains { member in
                    member.decl.asProtocol((any NamedDeclSyntax).self).map { Identifier($0.name) == identifier } == true
                }
            default: return false
            }
        }
    }
}
