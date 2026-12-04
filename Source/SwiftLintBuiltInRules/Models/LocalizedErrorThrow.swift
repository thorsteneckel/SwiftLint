import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// The stable identity and localized user text of one explicitly thrown Foundation error.
struct LocalizedErrorThrow {
    struct Identity: Hashable {
        let domain: [UInt8]
        let code: String
    }

    struct Message {
        let arguments: [[UInt8]]
        let position: AbsolutePosition
    }

    let call: FunctionCallExprSyntax
    let name: TokenSyntax
    let domain: LabeledExprSyntax
    let code: ExprSyntax

    init?(_ node: ThrowStmtSyntax) {
        guard let call = node.expression.as(FunctionCallExprSyntax.self), !call.hasError,
              call.trailingClosure == nil, (2...3).contains(call.arguments.count),
              let first = call.arguments.first, first.label?.text == "domain",
              let second = call.arguments.dropFirst().first, second.label?.text == "code",
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              !sequence(first: Syntax(node), next: \.parent).contains(where: { ancestor in
                  let group = ancestor.asProtocol((any DeclGroupSyntax).self)
                  return group?.inheritanceClause?.inheritedTypes.contains { item in
                      ["Error", "LocalizedError", "CustomNSError", "NSError"].contains(
                          item.type.lastToken(viewMode: .sourceAccurate)?.text
                      )
                  } == true
              }) else { return nil }
        self.call = call
        self.name = name
        domain = first
        code = second.expression
    }

    func resolve(
        constants: FileLocalConstants, types: SourceKitExpressionTypes, path: URL, arguments: [String]
    ) -> (Identity, Message?)? {
        let source = ErrorPresentationSource(constants: constants, path: path, arguments: arguments)
        guard types[call] == "Foundation.NSError",
              let label = domain.label, source.symbol(label, "init(domain:code:userInfo:)", ["Foundation.NSError"]),
              let text = source.literal(domain.expression), Self.isApplicationDomain(text),
              let number = source.number(code) else { return nil }
        let identity = Identity(domain: Array(text.utf8), code: number)
        guard let last = call.arguments.last, last.label?.text == "userInfo",
              let value = source.value(last.expression)?.as(DictionaryExprSyntax.self),
              let only = value.content.as(DictionaryElementListSyntax.self)?.onlyElement,
              let name = only.key.lastToken(viewMode: .sourceAccurate),
              source.symbol(name, "NSLocalizedDescriptionKey", ["Foundation.NSError"]),
              let expression = source.value(only.value), types[expression] == "Swift.String",
              let lookup = expression.as(FunctionCallExprSyntax.self),
              let arguments = source.localization(lookup) else { return (identity, nil) }
        return (identity, Message(arguments: arguments, position: lookup.positionAfterSkippingLeadingTrivia))
    }

    private static func isApplicationDomain(_ text: String) -> Bool {
        let labels = text.split(separator: ".", omittingEmptySubsequences: false)
        let domain = text.lowercased()
        let systemDomains = ["com.apple", "org.swift"]
        guard labels.count >= 2, !systemDomains.contains(where: { domain == $0 || domain.hasPrefix($0 + ".") })
        else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.utf8.allSatisfy { byte in
                (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45
            }
        }
    }
}

private struct ErrorPresentationSource {
    let constants: FileLocalConstants
    let path: URL
    let arguments: [String]

    func value(_ expression: ExprSyntax) -> ExprSyntax? {
        var visited = Set<Int>()
        return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
    }

    func literal(_ expression: ExprSyntax) -> String? {
        value(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    func symbol(_ token: TokenSyntax, _ name: String, _ modules: Set<String>) -> Bool {
        token.refersToSystemSymbol(named: name, inModules: modules, in: path, compilerArguments: arguments)
    }

    func number(_ expr: ExprSyntax) -> String? {
        guard let value = value(expr) else { return nil }
        let negative = value.as(PrefixOperatorExprSyntax.self)
        guard negative == nil || negative?.operator.text == "-",
              let literal = (negative?.expression ?? value).as(IntegerLiteralExprSyntax.self) else { return nil }
        let digits = literal.literal.text.replacingOccurrences(of: "_", with: "")
        let prefixes = [("0x", 16), ("0o", 8), ("0b", 2)]
        let radix = prefixes.first { digits.hasPrefix($0.0) }
        let magnitude = digits.dropFirst(radix?.0.count ?? 0)
        guard let number = UInt64(magnitude, radix: radix?.1 ?? 10) else { return nil }
        return (negative != nil && number > 0 ? "-" : "") + String(number)
    }

    func localization(_ call: FunctionCallExprSyntax) -> [[UInt8]]? {
        guard call.trailingClosure == nil, let first = call.arguments.first, let key = literal(first.expression),
              !key.isEmpty, let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
        let family: String
        if let label = first.label, label.text == "localized" {
            let names = [
                "init(localized:table:bundle:locale:comment:)",
                "init(localized:defaultValue:table:bundle:locale:comment:)",
            ]
            guard names.contains(where: { symbol(label, $0, ["Foundation"]) }) else { return nil }
            family = "String(localized:)"
        } else {
            guard first.label == nil,
                  symbol(name, "NSLocalizedString(_:tableName:bundle:value:comment:)", ["Foundation"])
            else { return nil }
            family = "NSLocalizedString"
        }
        var result = [family, key]
        for arg in call.arguments.dropFirst() {
            guard let label = arg.label?.text else { return nil }
            result.append(label)
            let stringLabels = ["table", "tableName", "defaultValue", "value", "comment"]
            if stringLabels.contains(label), let text = literal(arg.expression) {
                result.append(text)
            } else if label == "bundle", let main = arg.expression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      symbol(main, "main", ["Foundation.NSBundle"]) {
                result.append("Bundle.main")
            } else {
                return nil
            }
        }
        return result.map { Array($0.utf8) }
    }
}
