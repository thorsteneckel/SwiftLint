import Foundation
import SwiftSyntax

/// Describes the top-level imports of a manifest whose PackageDescription names are not locally shadowed.
struct PackageManifestImports {
    let modules: Set<String>

    init?(_ source: SourceFileSyntax) {
        guard !source.hasError, !source.statements.contains(where: Self.shadowsPackageName) else { return nil }
        let imports = source.statements.compactMap { $0.item.as(ImportDeclSyntax.self) }
        guard imports.contains(where: {
            $0.importKindSpecifier == nil && $0.path.trimmedDescription == "PackageDescription"
        }) else { return nil }
        modules = Set(imports.map(\.path.trimmedDescription))
    }

    private static func shadowsPackageName(_ item: CodeBlockItemSyntax) -> Bool {
        let names = ["Package", "PackageDescription"]
        if let conditional = item.item.as(IfConfigDeclSyntax.self) {
            return conditional.tokens(viewMode: .sourceAccurate).contains { names.contains($0.text) }
        }
        let backtick = CharacterSet(charactersIn: "`")
        if let declaration = item.item.as(DeclSyntax.self)?.asProtocol((any NamedDeclSyntax).self) {
            return names.contains(declaration.name.text.trimmingCharacters(in: backtick))
        }
        return item.item.as(VariableDeclSyntax.self)?.bindings.contains { binding in
            binding.pattern.tokens(viewMode: .sourceAccurate).contains { token in
                names.contains(token.text.trimmingCharacters(in: backtick))
            }
        } == true
    }
}
