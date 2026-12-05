import Foundation
import SwiftLintCore
import SwiftSyntax

/// Reconstructs final settings on a single, local Foundation parser at its parse call.
struct XMLParserTrace {
    let parseName: TokenSyntax
    let inputLabel: String
    let settings: [String: ExprSyntax]
    let origins: XMLInputOrigins
    let path: URL
    let arguments: [String]

    var resolvesEntities: Bool {
        value("shouldResolveExternalEntities")?.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true)
    }

    var policy: String? {
        guard let name = value("externalEntityResolvingPolicy")?.as(MemberAccessExprSyntax.self)?.declName.baseName,
              XMLInputOrigins.isFoundation(name, named: ["XMLParser", "ExternalEntityResolvingPolicy", name.text],
                                           path: path, arguments: arguments) else { return nil }
        return name.text
    }

    func unset(_ key: String) -> Bool { settings[key] == nil || value(key)?.is(NilLiteralExprSyntax.self) == true }

    func value(_ key: String) -> ExprSyntax? {
        guard let expression = settings[key] else { return nil }
        var seen = Set<Int>()
        return origins.constants.value(of: expression, in: path, arguments: arguments, visited: &seen)
    }

    init?(call: FunctionCallExprSyntax, origins: XMLInputOrigins, inputs: Set<String>, path: URL, arguments: [String]) {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let receiver = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
              let binding = origins.constants.initializer(for: receiver, in: path, arguments: arguments),
              let input = Self.input(of: binding.expression, path: path, arguments: arguments), let label = input.label,
              origins.isExternal(input.expression, networkURL: label.text == "contentsOf", configured: inputs,
                                 path: path, arguments: arguments),
              XMLInputOrigins.isFoundation(member.declName.baseName, named: ["XMLParser", "parse()"],
                                           path: path, arguments: arguments),
              let first = Self.statement(containing: binding.expression),
              let last = Self.statement(containing: ExprSyntax(call)),
              let list = Self.statements(after: first, through: last),
              last.tokens(viewMode: .sourceAccurate).count(where: { $0.text == receiver.text }) == 1
        else { return nil }
        var settings = [String: ExprSyntax]()
        for item in list {
            let uses = item.tokens(viewMode: .sourceAccurate).count { $0.text == receiver.text }
            guard uses > 0 else { continue }
            guard uses == 1, let assignment = item.item.as(InfixOperatorExprSyntax.self),
                  assignment.operator.is(AssignmentExprSyntax.self),
                  let property = assignment.leftOperand.as(MemberAccessExprSyntax.self),
                  property.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == receiver.text,
                  XMLInputOrigins.isFoundation(property.declName.baseName,
                                               named: ["XMLParser", property.declName.baseName.text],
                                               path: path, arguments: arguments) else { return nil }
            settings[property.declName.baseName.text] = assignment.rightOperand
        }
        self.parseName = member.declName.baseName
        self.inputLabel = label.text
        self.settings = settings
        self.origins = origins
        self.path = path
        self.arguments = arguments
    }

    private static func input(of expression: ExprSyntax, path: URL, arguments: [String]) -> LabeledExprSyntax? {
        let value = expression.as(ForceUnwrapExprSyntax.self)?.expression ?? expression
        guard let call = value.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
              let label = item.label, ["data", "contentsOf", "stream"].contains(label.text),
              XMLInputOrigins.isFoundation(label, named: ["XMLParser", "init(\(label.text):)"],
                                           path: path, arguments: arguments) else { return nil }
        return item
    }

    private static func statement(containing expression: ExprSyntax) -> CodeBlockItemSyntax? {
        var node = expression.parent
        while let current = node {
            if let item = current.as(CodeBlockItemSyntax.self) {
                return item
            }
            node = current.parent
        }
        return nil
    }

    private static func statements(after first: CodeBlockItemSyntax, through last: CodeBlockItemSyntax)
        -> [CodeBlockItemSyntax]? {
        guard let list = last.parent?.as(CodeBlockItemListSyntax.self),
              list.parent?.is(SourceFileSyntax.self) == false else { return nil }
        if list.id == first.parent?.id {
            if let declaration = first.item.as(VariableDeclSyntax.self), declaration.bindings.count == 1 {
                return list.filter { $0.position > first.position && $0.position < last.position }
            }
            if let check = first.item.as(GuardStmtSyntax.self), check.conditions.count == 1 {
                return list.filter { $0.position > first.position && $0.position < last.position }
            }
        }
        if let expression = first.item.as(ExpressionStmtSyntax.self)?.expression,
           let conditional = expression.as(IfExprSyntax.self), conditional.conditions.count == 1,
           conditional.body.statements.id == list.id {
            return list.filter { $0.position < last.position }
        }
        return nil
    }
}

final class XMLParserTraceVisitor: SyntaxVisitor {
    var origins = XMLInputOrigins()
    var parses = [FunctionCallExprSyntax]()

    override func visitPost(_ node: VariableDeclSyntax) { origins.constants.record(node) }

    override func visitPost(_ node: OptionalBindingConditionSyntax) { origins.constants.record(node) }

    override func visitPost(_ node: FunctionParameterSyntax) { origins.record(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if node.arguments.isEmpty, node.trailingClosure == nil,
           node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "parse" {
            parses.append(node)
        }
    }
}
