import Foundation
import SwiftLintCore
import SwiftSyntax

struct ExternalXMLParserPolicyRule: AnalyzerRule {
    var configuration = XMLInputConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "external_xml_parser_policy",
        name: "External XML Parser Policy",
        description: "Review unrestricted external entity resolution when parsing external XML",
        rationale: """
            An XMLParser can report external entities and permit their resolution from any origin. The
            analyzer checks both settings on the same local parser when parse() is called. It recognizes
            literal HTTP(S) input URLs and input parameters or factories listed under `untrusted_inputs`
            by their resolved declaration paths, for example App.decode(_:).payload or App.fetchXML().

            Select the external entity policy required by the input contract. Parsers passed to another
            component, assigned a custom delegate or configured with an explicit URL set require a
            separate review. Input size and limits on internal entity expansion are separate concerns.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let context = Context(origins: visitor.origins, inputs: configuration.untrustedInputs,
                              path: path, arguments: compilerArguments)
        return visitor.parses.compactMap { call in
            guard let token = context.unrestrictedParse(call) else { return nil }
            let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private struct Context {
        let origins: XMLInputOrigins
        let inputs: Set<String>
        let path: URL
        let arguments: [String]

        func unrestrictedParse(_ call: FunctionCallExprSyntax) -> TokenSyntax? {
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  let receiver = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = origins.constants.initializer(for: receiver, in: path, arguments: arguments),
                  isExternalParser(binding.expression),
                  isParserMember(member.declName.baseName, "parse()"),
                  let first = statement(containing: binding.expression),
                  let last = statement(containing: ExprSyntax(call)),
                  let list = statements(after: first, through: last),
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
                      isParserMember(property.declName.baseName, property.declName.baseName.text) else { return nil }
                settings[property.declName.baseName.text] = assignment.rightOperand
            }
            guard settings["delegate"].map({ $0.is(NilLiteralExprSyntax.self) }) ?? true,
                  settings["allowedExternalEntityURLs"].map({ $0.is(NilLiteralExprSyntax.self) }) ?? true,
                  let enabled = value(of: settings["shouldResolveExternalEntities"]),
                  enabled.as(BooleanLiteralExprSyntax.self)?.literal.tokenKind == .keyword(.true),
                  let policy = value(of: settings["externalEntityResolvingPolicy"]),
                  let name = policy.as(MemberAccessExprSyntax.self)?.declName.baseName, name.text == "always",
                  XMLInputOrigins.isFoundation(name, named: ["XMLParser", "ExternalEntityResolvingPolicy", "always"],
                                               path: path, arguments: arguments) else { return nil }
            return member.declName.baseName
        }

        private func statements(
            after first: CodeBlockItemSyntax, through last: CodeBlockItemSyntax
        ) -> [CodeBlockItemSyntax]? {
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

        private func isExternalParser(_ expression: ExprSyntax) -> Bool {
            let value = expression.as(ForceUnwrapExprSyntax.self)?.expression ?? expression
            guard let call = value.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
                  let label = item.label, ["data", "contentsOf", "stream"].contains(label.text),
                  isParserMember(label, "init(\(label.text):)") else { return false }
            return origins.isExternal(item.expression, networkURL: label.text == "contentsOf",
                                      configured: inputs, path: path, arguments: arguments)
        }

        private func isParserMember(_ token: TokenSyntax, _ name: String) -> Bool {
            XMLInputOrigins.isFoundation(token, named: ["XMLParser", name], path: path, arguments: arguments)
        }

        private func value(of expression: ExprSyntax?) -> ExprSyntax? {
            guard let expression else { return nil }
            var seen = Set<Int>()
            return origins.constants.value(of: expression, in: path, arguments: arguments, visited: &seen)
        }

        private func statement(containing expression: ExprSyntax) -> CodeBlockItemSyntax? {
            var node = expression.parent
            while let current = node {
                if let item = current.as(CodeBlockItemSyntax.self) { return item }
                node = current.parent
            }
            return nil
        }
    }

    private final class Visitor: SyntaxVisitor {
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
}
