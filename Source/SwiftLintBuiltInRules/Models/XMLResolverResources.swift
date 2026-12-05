import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct XMLResolverResources {
    let trace: XMLParserTrace
    let types: SourceKitExpressionTypes
    let definitions: XMLDelegateDefinitions
    let permitted: Set<URL>
    let unrestrictedResolvers: Set<String>

    func finding() -> String? {
        guard trace.resolvesEntities, let policy = trace.policy, ["always", "noNetwork"].contains(policy)
        else { return nil }
        if trace.unset("delegate") {
            guard let selection = trace.value("allowedExternalEntityURLs")?.as(ArrayExprSyntax.self),
                  types[selection]?.hasPrefix("Swift.Set<") == true else { return nil }
            let resources = selection.elements.compactMap { resource($0.expression) }
            guard resources.contains(where: { candidates in
                candidates.isDisjoint(with: permitted) && (policy == "always" || candidates.allSatisfy(\.isFileURL))
            })
            else { return nil }
            return "The selected XML resources include a URL outside the configured permitted set"
        }
        guard trace.unset("allowedExternalEntityURLs"), !unrestrictedResolvers.isEmpty,
              let methods = definitions.methods(for: trace, types: types),
              methods.contains(where: forwardsUnrestrictedIdentifier) else { return nil }
        return "The active XML delegate forwards an unrestricted entity identifier to a configured resolver"
    }

    private func resource(_ expression: ExprSyntax) -> Set<URL>? {
        var seen = Set<Int>()
        guard let value = trace.origins.constants.value(of: expression, in: trace.path,
                                                        arguments: trace.arguments, visited: &seen) else { return nil }
        let base = value.as(ForceUnwrapExprSyntax.self)?.expression ?? value
        guard let call = base.as(FunctionCallExprSyntax.self), let arg = call.arguments.onlyElement,
              let label = arg.label,
              let string = arg.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              XMLInputOrigins.isFoundation(label, named: ["URL", "init(\(label.text):)"], path: trace.path,
                                           arguments: trace.arguments) else { return nil }
        if label.text == "string" {
            return XMLResolverResourcePolicyConfiguration.resource(string).map { [$0] }
        }
        guard label.text == "fileURLWithPath", string.hasPrefix("/"), !string.utf8.contains(0),
              !string.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        let directory = URL(fileURLWithPath: string, isDirectory: true)
        return string.hasSuffix("/") ? [directory] : [directory, URL(fileURLWithPath: string, isDirectory: false)]
    }

    private func forwardsUnrestrictedIdentifier(_ method: FunctionDeclSyntax) -> Bool {
        let callback = "parser:resolveExternalEntityName:systemID:"
        guard method.name.text == "parser", let item = method.body?.statements.onlyElement,
              let expression = item.item.as(ReturnStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self),
              let call = expression.as(FunctionCallExprSyntax.self),
              let function = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              let functionUSR = XMLDelegateDefinitions.usr(function, trace: trace),
              unrestrictedResolvers.contains(functionUSR), XMLDelegateDefinitions.implements(method, selector: callback,
                                                                                             trace: trace)
        else { return false }
        let parameters = method.signature.parameterClause.parameters.dropFirst().compactMap { parameter in
            XMLDelegateDefinitions.usr(parameter.secondName ?? parameter.firstName, trace: trace)
        }
        return call.arguments.contains { argument in
            guard let name = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let usr = XMLDelegateDefinitions.usr(name, trace: trace) else { return false }
            return parameters.contains(usr)
        }
    }
}
