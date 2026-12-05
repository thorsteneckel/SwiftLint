import Foundation
import SwiftSyntax

/// Resolves the documented declaration and every enclosing nominal or extension type.
final class PublicDocCVisibility {
    private let path: URL
    private let arguments: [String]
    private var resolutions = [AbsolutePosition: ResolvedSymbolPath]()

    init(path: URL, arguments: [String]) {
        self.path = path
        self.arguments = arguments
    }

    private func resolve(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        let position = token.positionAfterSkippingLeadingTrivia
        if let result = resolutions[position] {
            return result
        }
        let result = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
        resolutions[position] = result
        return result
    }

    func isPublicDeclaration(_ token: TokenSyntax) -> Bool {
        guard resolve(token)?.isPublicAPI == true else { return false }
        guard let declaration = sequence(first: Syntax(token), next: \.parent)
            .first(where: { $0.is(DeclSyntax.self) }) else { return false }
        for owner in sequence(first: declaration, next: \.parent).dropFirst() {
            if let ext = owner.as(ExtensionDeclSyntax.self) {
                guard let names = Self.qualifiedName(ext.extendedType), let last = names.last,
                      resolve(last)?.components.count == names.count + 1,
                      names.allSatisfy({ resolve($0)?.isPublicAPI == true }) else { return false }
            } else if let named = owner.asProtocol((any NamedDeclSyntax).self),
                      resolve(named.name)?.isPublicAPI != true {
                return false
            }
        }
        return true
    }

    private static func qualifiedName(_ type: TypeSyntax) -> [TokenSyntax]? {
        if let simple = type.as(IdentifierTypeSyntax.self), simple.genericArgumentClause == nil {
            return [simple.name]
        }
        guard let member = type.as(MemberTypeSyntax.self), member.genericArgumentClause == nil,
              let base = qualifiedName(member.baseType) else { return nil }
        return base + [member.name]
    }
}
