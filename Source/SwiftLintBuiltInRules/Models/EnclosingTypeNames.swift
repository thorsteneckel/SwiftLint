import Foundation
import SwiftSyntax

/// Resolves the compiler-qualified owning type, including uses in extensions.
struct EnclosingTypeNames {
    let path: URL
    let arguments: [String]
    private var names = [AbsolutePosition: String]()

    init(path: URL, arguments: [String]) {
        self.path = path
        self.arguments = arguments
    }

    mutating func name(containing reference: TokenSyntax) -> String? {
        guard let token = Self.owner(of: reference) else { return nil }
        if let name = names[token.position] {
            return name
        }
        guard let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments) else { return nil }
        let name = symbol.components.joined(separator: ".")
        names[token.position] = name
        return name
    }

    private static func owner(of token: TokenSyntax) -> TokenSyntax? {
        var parent = token.parent
        while let node = parent {
            if let ext = node.as(ExtensionDeclSyntax.self) {
                return ext.extendedType.as(IdentifierTypeSyntax.self)?.name ??
                    ext.extendedType.as(MemberTypeSyntax.self)?.name
            }
            if node.asProtocol((any DeclGroupSyntax).self) != nil {
                return node.asProtocol((any NamedDeclSyntax).self)?.name
            }
            parent = node.parent
        }
        return nil
    }
}
