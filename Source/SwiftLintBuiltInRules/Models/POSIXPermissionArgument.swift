import Foundation
import SwiftLintCore
import SwiftSyntax

/// A verified POSIX mode argument or Foundation POSIX permissions attribute.
struct POSIXPermissionArgument {
    let expression: ExprSyntax
    let operation: String

    static func find(
        in tree: SourceFileSyntax, at path: URL, arguments: [String], accepting: @escaping (ExprSyntax) -> Bool
    ) -> [Self] {
        let visitor = Visitor(path: path, arguments: arguments, accepting: accepting)
        visitor.walk(tree)
        return visitor.permissions
    }
}

private extension POSIXPermissionArgument {
    final class Visitor: SyntaxVisitor {
        let path: URL
        let arguments: [String]
        let accepting: (ExprSyntax) -> Bool
        var permissions = [POSIXPermissionArgument]()

        init(path: URL, arguments: [String], accepting: @escaping (ExprSyntax) -> Bool) {
            self.accepting = accepting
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
               accepting(expression), isPOSIX(name, arity: node.arguments.count) {
                permissions.append(POSIXPermissionArgument(expression: expression, operation: name.text))
            } else if let attributes = attributeDictionary(in: node, named: name.text) {
                collect(attributes, method: name)
            }
        }

        private func collect(_ attributes: DictionaryElementListSyntax, method: TokenSyntax) {
            let methods: Set<String> = [
                "setAttributes(_:ofItemAtPath:)",
                "createFile(atPath:contents:attributes:)",
                "createDirectory(at:withIntermediateDirectories:attributes:)",
                "createDirectory(atPath:withIntermediateDirectories:attributes:)",
            ]
            for element in attributes {
                guard let member = element.key.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      member.text == "posixPermissions", accepting(element.value),
                      foundation(member, owner: "FileAttributeKey", names: ["posixPermissions"]),
                      foundation(method, owner: "FileManager", names: methods) else { continue }
                permissions.append(POSIXPermissionArgument(expression: element.value, operation: method.text))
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
