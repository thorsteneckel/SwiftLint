import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct WebNavigationSymbols {
    struct Decision {
        let action: TokenSyntax
        let reply: TokenSyntax?
    }

    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants

    func decision(_ method: FunctionDeclSyntax, registered: Set<String>) -> Decision? {
        let session = "c:objc(pl)WKNavigationDelegate(im)webView:decidePolicyForNavigationAction:"
        let page = "s:6WebKit0A4PageC18NavigationDecidingP12decidePolicy3for11preferences"
        guard let info = cursor(method.name), let usr = info["key.usr"] as? String, registered.contains(usr),
              let entries = info["key.overrides"] as? [[String: any SourceKitRepresentable]] else { return nil }
        let witnesses = entries.compactMap { $0["key.usr"] as? String }
        let params = method.signature.parameterClause.parameters
        if witnesses.contains(where: { $0.hasPrefix(page) }), let action = params.first,
           action.firstName.text == "for" {
            return Decision(action: action.secondName ?? action.firstName, reply: nil)
        }
        let callbacks = [session + "decisionHandler:", session + "preferences:decisionHandler:"]
        guard !Set(witnesses).isDisjoint(with: callbacks),
              let param = params.first(where: { $0.firstName.text == "decidePolicyFor" }) else { return nil }
        let reply = params.first(where: { $0.firstName.text == "decisionHandler" })
        return Decision(action: param.secondName ?? param.firstName, reply: reply.map { $0.secondName ?? $0.firstName })
    }

    func policy(_ input: ExprSyntax) -> (name: String, token: TokenSyntax)? {
        let origin = value(input)
        let expression = origin.as(TupleExprSyntax.self)?.elements.first?.expression ?? origin
        guard let token = expression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              let info = cursor(token), info["key.is_system"]?.isEqualTo(true) == true,
              let usr = info["key.usr"] as? String,
              usr.hasPrefix("c:@E@WKNavigationActionPolicy@WKNavigationActionPolicy")
        else { return nil }
        return (token.text, token)
    }

    func replyValue(_ call: FunctionCallExprSyntax, decision: Decision) -> ExprSyntax? {
        guard let reply = decision.reply, let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
              refers(name, to: reply) else { return nil }
        return call.arguments.first?.expression
    }

    enum Projection { case action, request, url, scheme }

    func projection(_ input: ExprSyntax, action: TokenSyntax, visited: Set<SyntaxIdentifier> = []) -> Projection? {
        let origin = value(input)
        guard !visited.contains(origin.id) else { return nil }
        let next = visited.union([origin.id])
        if let optional = origin.as(OptionalChainingExprSyntax.self) {
            return projection(optional.expression, action: action, visited: next)
        }
        if let name = origin.as(DeclReferenceExprSyntax.self)?.baseName, refers(name, to: action) {
            return .action
        }
        if let call = origin.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
           let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
           system(member.declName.baseName) == "s:SS10lowercasedSSyF",
           projection(base, action: action, visited: next) == .scheme {
            return .scheme
        }
        guard let member = origin.as(MemberAccessExprSyntax.self), let base = member.base,
              let usr = system(member.declName.baseName), let parent = projection(base, action: action, visited: next)
        else { return nil }
        switch parent {
        case .action where usr == "c:objc(cs)WKNavigationAction(py)request" ||
            usr.hasPrefix("s:6WebKit0A4PageC16NavigationActionV7request"):
            return .request
        case .request where usr.hasSuffix("10URLRequestV3urlAA3URLVSgvp") &&
            (usr.hasPrefix("s:10Foundation") || usr.hasPrefix("s:20FoundationEssentials")):
            return .url
        case .url where usr.hasSuffix("3URLV6schemeSSSgvp") &&
            (usr.hasPrefix("s:10Foundation") || usr.hasPrefix("s:20FoundationEssentials")):
            return .scheme
        default:
            return nil
        }
    }

    func literal(_ expression: ExprSyntax) -> String? {
        value(expression).as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    func value(_ expression: ExprSyntax) -> ExprSyntax {
        var seen = Set<Int>()
        var value = expression
        while let name = value.as(DeclReferenceExprSyntax.self)?.baseName,
              let next = constants.initializer(for: name, in: path, arguments: arguments),
              seen.insert(next.offset).inserted {
            value = next.expression
        }
        return value
    }

    func swiftSymbol(_ token: TokenSyntax) -> String? {
        guard let info = cursor(token), info["key.modulename"] as? String == "Swift",
              info["key.is_system"]?.isEqualTo(true) == true else { return nil }
        return info["key.usr"] as? String
    }

    private func system(_ token: TokenSyntax) -> String? {
        guard let info = cursor(token), info["key.is_system"]?.isEqualTo(true) == true else { return nil }
        return info["key.usr"] as? String
    }

    private func refers(_ token: TokenSyntax, to declared: TokenSyntax) -> Bool {
        guard token.text == declared.text,
              let info = cursor(token), path.matchesSourceKitFilePath(info["key.filepath"] as? String)
        else { return false }
        return info["key.offset"] as? Int64 == Int64(declared.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    private func cursor(_ name: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}
