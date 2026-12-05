import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A newly constructed error at a throw site, including the compiler's selected initializer or factory.
struct ThrownErrorFactory {
    let call: FunctionCallExprSyntax
    let token: TokenSyntax

    init?(_ node: ThrowStmtSyntax) {
        guard let call = node.expression.as(FunctionCallExprSyntax.self), !call.hasError,
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
        self.call = call
        token = name
    }

    func isEmptyNSError(
        constants: FileLocalConstants, types: SourceKitExpressionTypes, path: URL, arguments: [String]
    ) -> Bool {
        guard types[call] == "Foundation.NSError", call.trailingClosure == nil, (2...3).contains(call.arguments.count),
              let first = call.arguments.first, let label = first.label, label.text == "domain",
              let second = call.arguments.dropFirst().first, second.label?.text == "code",
              label.refersToSystemSymbol(
                  named: "init(domain:code:userInfo:)", inModules: ["Foundation.NSError"],
                  in: path, compilerArguments: arguments
              )
        else { return false }
        func value(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }
        guard value(first.expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue?.isEmpty == true,
              let code = value(second.expression), Self.isZero(code) else { return false }
        if call.arguments.count == 2 {
            return true
        }
        guard let last = call.arguments.last, last.label?.text == "userInfo", let info = value(last.expression)
        else { return false }
        if info.is(NilLiteralExprSyntax.self) {
            return true
        }
        return info.as(DictionaryExprSyntax.self)?.content.as(TokenSyntax.self)?.tokenKind == .colon
    }

    private static func isZero(_ expression: ExprSyntax) -> Bool {
        var value = expression
        if let signed = value.as(PrefixOperatorExprSyntax.self), signed.operator.text == "-" {
            value = signed.expression
        }
        guard let number = value.as(IntegerLiteralExprSyntax.self)?.literal.text else { return false }
        let digits = number.replacingOccurrences(of: "_", with: "")
        let prefix = ["0x", "0o", "0b"].contains { digits.hasPrefix($0) } ? 2 : 0
        let magnitude = digits.dropFirst(prefix)
        return !magnitude.isEmpty && magnitude.allSatisfy { $0 == "0" }
    }

    func isConfigured(_ usrs: Set<String>, path: URL, arguments: [String]) -> Bool {
        guard !usrs.isEmpty else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let kind = info["key.kind"] as? String else { return false }
        let functions = [
            "source.lang.swift.ref.function.free",
            "source.lang.swift.ref.function.method.static",
            "source.lang.swift.ref.function.method.class",
            "source.lang.swift.ref.function.method.instance",
            "source.lang.swift.ref.function.constructor",
        ]
        if functions.contains(kind), let usr = info["key.usr"] as? String {
            return usrs.contains(usr)
        }
        let types = [
            "source.lang.swift.ref.struct",
            "source.lang.swift.ref.class",
            "source.lang.swift.ref.enum",
            "source.lang.swift.ref.typealias",
        ]
        guard types.contains(kind),
              let alternatives = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
        else { return false }
        let selected = alternatives.compactMap { symbol -> String? in
            guard symbol["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true
            else { return nil }
            return symbol["key.usr"] as? String
        }
        return selected.onlyElement.map(usrs.contains) == true
    }
}
