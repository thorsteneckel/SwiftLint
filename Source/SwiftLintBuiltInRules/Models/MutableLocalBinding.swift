import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A reference to a plain stored local variable or an unadorned inout parameter in this file.
struct MutableLocalBinding {
    let position: AbsolutePosition
    let variable: VariableDeclSyntax?

    init?(_ reference: DeclReferenceExprSyntax, file: SwiftLintFile, path: URL, arguments: [String]) {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(reference.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let symbol = try? request.sendIfNotDisabled(),
              symbol["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              path.matchesSourceKitFilePath(symbol["key.filepath"] as? String),
              let offset = symbol["key.offset"] as? Int64 else { return nil }
        position = AbsolutePosition(utf8Offset: Int(offset))
        guard let name = file.syntaxTree.token(at: position) else { return nil }
        if let parameter = name.parent?.as(FunctionParameterSyntax.self) {
            guard parameter.attributes.isEmpty, parameter.modifiers.isEmpty,
                  let type = parameter.type.as(AttributedTypeSyntax.self), type.attributes.isEmpty,
                  let specifier = type.specifiers.onlyElement?.as(SimpleTypeSpecifierSyntax.self),
                  specifier.specifier.tokenKind == .keyword(.inout)
            else { return nil }
            variable = nil
        } else {
            guard let binding = name.parent?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                  binding.accessorBlock == nil, let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self),
                  declaration.bindingSpecifier.tokenKind == .keyword(.var), declaration.attributes.isEmpty,
                  declaration.modifiers.isEmpty else { return nil }
            variable = declaration
        }
    }
}
