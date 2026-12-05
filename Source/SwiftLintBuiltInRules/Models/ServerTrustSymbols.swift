import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Identity checks for Apple's challenge, reply parameter, credential and evaluation APIs.
struct ServerTrustSymbols {
    let path: URL
    let arguments: [String]
    let constants: FileLocalConstants
    let trustedValidators: Set<String>

    func parameters(of method: FunctionDeclSyntax) -> (challenge: TokenSyntax, reply: TokenSyntax?)? {
        let session = "c:objc(pl)NSURLSessionDelegate(im)URLSession:didReceiveChallenge:completionHandler:"
        let task = "c:objc(pl)NSURLSessionTaskDelegate(im)URLSession:task:didReceiveChallenge:completionHandler:"
        let parameters = method.signature.parameterClause.parameters
        guard let witnesses = cursor(method.name)?["key.overrides"] as? [[String: any SourceKitRepresentable]],
              witnesses.contains(where: { ($0["key.usr"] as? String).map { [session, task].contains($0) } == true }),
              let challenge = parameters.first(where: { $0.firstName.text == "didReceive" }),
              let last = parameters.last else { return nil }
        let reply = last.firstName.text == "completionHandler" ? (last.secondName ?? last.firstName) : nil
        guard reply != nil || method.signature.effectSpecifiers?.asyncSpecifier != nil else { return nil }
        return (challenge.secondName ?? challenge.firstName, reply)
    }

    func submission(_ expression: ExprSyntax, challenge: TokenSyntax, reply: TokenSyntax?) -> (Int, TokenSyntax)? {
        let items: LabeledExprListSyntax
        let location: TokenSyntax
        if let reply {
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName, refers(name, to: reply)
            else { return nil }
            items = call.arguments
            location = name
        } else {
            guard let tuple = value(expression).as(TupleExprSyntax.self),
                  let token = expression.firstToken(viewMode: .sourceAccurate) else { return nil }
            items = tuple.elements
            location = token
        }
        guard items.count == 2, let first = items.first?.expression,
              let disposition = value(first).as(MemberAccessExprSyntax.self)?.declName.baseName,
              system(disposition, "c:@E@NSURLSessionAuthChallengeDisposition@NSURLSessionAuthChallengeUseCredential"),
              let last = items.last?.expression, let credential = value(last).as(FunctionCallExprSyntax.self),
              let item = credential.arguments.onlyElement, let label = item.label, label.text == "trust",
              system(label, "c:objc(cs)NSURLCredential(im)initWithTrust:"),
              let origin = trust(item.expression, challenge: challenge) else { return nil }
        return (origin, location)
    }

    func isCredentialCreation(_ expression: ExprSyntax) -> Bool {
        guard let call = expression.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
              item.expression.is(DeclReferenceExprSyntax.self), let label = item.label else { return false }
        return system(label, "c:objc(cs)NSURLCredential(im)initWithTrust:")
    }

    func evaluatedTrust(_ condition: ExprSyntax, challenge: TokenSyntax) -> Int? {
        guard let call = condition.as(FunctionCallExprSyntax.self),
              let token = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              let first = call.arguments.first, let id = trust(first.expression, challenge: challenge),
              let info = cursor(token), let usr = info["key.usr"] as? String else { return nil }
        if usr == "c:@F@SecTrustEvaluateWithError", info["key.is_system"]?.isEqualTo(true) == true {
            return id
        }
        return trustedValidators.contains(usr) ? id : nil
    }

    private func trust(_ input: ExprSyntax, challenge: TokenSyntax) -> Int? {
        let source = value(input)
        let unwrapped = source.as(ForceUnwrapExprSyntax.self)?.expression ?? source
        guard let member = unwrapped.as(MemberAccessExprSyntax.self),
              system(member.declName.baseName, "c:objc(cs)NSURLProtectionSpace(py)serverTrust"), let base = member.base,
              let space = value(base).as(MemberAccessExprSyntax.self),
              system(space.declName.baseName, "c:objc(cs)NSURLAuthenticationChallenge(py)protectionSpace"),
              let parent = space.base else { return nil }
        var original = parent
        var seen = Set<Int>()
        while let token = original.as(DeclReferenceExprSyntax.self)?.baseName {
            if refers(token, to: challenge) {
                return member.positionAfterSkippingLeadingTrivia.utf8Offset
            }
            guard let alias = constants.initializer(for: token, in: path, arguments: arguments),
                  seen.insert(alias.offset).inserted else { return nil }
            original = alias.expression
        }
        return nil
    }

    private func value(_ expression: ExprSyntax) -> ExprSyntax {
        var seen = Set<Int>()
        return constants.value(of: expression, in: path, arguments: arguments, visited: &seen) ?? expression
    }

    private func refers(_ token: TokenSyntax, to declaration: TokenSyntax) -> Bool {
        guard token.text == declaration.text, let info = cursor(token),
              path.matchesSourceKitFilePath(info["key.filepath"] as? String) else { return false }
        return info["key.offset"] as? Int64 == Int64(declaration.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    private func system(_ token: TokenSyntax, _ usr: String) -> Bool {
        guard let info = cursor(token), info["key.is_system"]?.isEqualTo(true) == true else { return false }
        return info["key.usr"] as? String == usr
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}
