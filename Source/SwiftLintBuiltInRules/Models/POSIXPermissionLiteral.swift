import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A direct integer literal passed as a mode argument or as Foundation's POSIX permissions attribute.
struct POSIXPermissionLiteral {
    let literal: TokenSyntax
    let value: Int
    let operation: String

    static func find(in file: SwiftLintFile, arguments: [String]) -> [Self] {
        guard let path = file.path else { return [] }
        let visitor = Visitor(path: path, arguments: arguments)
        visitor.walk(file.syntaxTree)
        return visitor.permissions
    }
}

private extension POSIXPermissionLiteral {
    final class Visitor: SyntaxVisitor {
        let path: URL
        let arguments: [String]
        var permissions = [POSIXPermissionLiteral]()

        init(path: URL, arguments: [String]) {
            self.path = path
            self.arguments = arguments
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let callee = node.calledExpression
            guard let name = callee.as(MemberAccessExprSyntax.self)?.declName.baseName ??
                callee.as(DeclReferenceExprSyntax.self)?.baseName else { return }
            if let index = modeIndex(operation: name.text, count: node.arguments.count),
               node.arguments.allSatisfy({ $0.label == nil }),
               let expression = node.arguments.dropFirst(index).first?.expression,
               let mode = permission(expression, name: name), isPOSIX(name, arity: node.arguments.count) {
                permissions.append(mode)
            } else if let attributes = attributeDictionary(in: node, named: name.text) {
                collect(attributes, method: name)
            }
        }

        private func permission(_ expression: ExprSyntax, name: TokenSyntax) -> POSIXPermissionLiteral? {
            guard let integer = expression.as(IntegerLiteralExprSyntax.self),
                  let value = integer.representedLiteralValue, (0...0o7777).contains(value) else { return nil }
            return POSIXPermissionLiteral(literal: integer.literal, value: value, operation: name.text)
        }

        private func collect(_ attributes: DictionaryElementListSyntax, method: TokenSyntax) {
            let methods: Set<String> = [
                "setAttributes(_:ofItemAtPath:)", "createFile(atPath:contents:attributes:)",
                "createDirectory(at:withIntermediateDirectories:attributes:)",
                "createDirectory(atPath:withIntermediateDirectories:attributes:)",
            ]
            for element in attributes {
                guard let member = element.key.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      member.text == "posixPermissions", let mode = permission(element.value, name: method),
                      foundation(member, owner: "FileAttributeKey", names: ["posixPermissions"]),
                      foundation(method, owner: "FileManager", names: methods) else { continue }
                permissions.append(mode)
            }
        }

        private func attributeDictionary(
            in call: FunctionCallExprSyntax, named name: String
        ) -> DictionaryElementListSyntax? {
            let argument: LabeledExprSyntax?
            switch name {
            case "setAttributes": argument = call.arguments.first
            case "createDirectory", "createFile": argument = call.arguments.first { $0.label?.text == "attributes" }
            default: return nil
            }
            return argument?.expression.as(DictionaryExprSyntax.self)?.content.as(DictionaryElementListSyntax.self)
        }

        private func modeIndex(operation: String, count: Int) -> Int? {
            switch (operation, count) {
            case ("umask", 1): 0
            case ("chmod", 2), ("fchmod", 2), ("lchmod", 2), ("mkdir", 2), ("mkfifo", 2), ("creat", 2): 1
            case ("open", 3), ("mkdirat", 3), ("mkfifoat", 3), ("fchmodat", 4): 2
            case ("openat", 4): 3
            default: nil
            }
        }

        private func isPOSIX(_ token: TokenSyntax, arity: Int) -> Bool {
            guard let symbol = resolved(token), symbol.count == 2, ["Darwin", "Glibc", "SwiftGlibc", "Musl", "Android"]
                .contains(symbol[0]) || symbol[0].hasPrefix("Darwin.") || symbol[0].hasPrefix("_DarwinFoundation")
            else { return false }
            return symbol[1] == token.text + "(" + String(repeating: "_:", count: arity) + ")"
        }

        private func foundation(_ token: TokenSyntax, owner: String, names: Set<String>) -> Bool {
            guard let symbol = resolved(token), symbol.count == 3,
                  ["Foundation", "FoundationEssentials"].contains(symbol[0]) else { return false }
            return symbol[1] == owner && names.contains(symbol[2])
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }
}
