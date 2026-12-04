import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

extension TokenSyntax {
    /// Whether this reference resolves to a plain parameter or an immutable stored local binding in this file.
    func refersToImmutableLocalValue(in file: SwiftLintFile, path: URL, compilerArguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: compilerArguments
        )
        guard let symbol = try? request.sendIfNotDisabled(),
              symbol["key.kind"]?.isEqualTo("source.lang.swift.ref.var.local") == true,
              path.matchesSourceKitFilePath(symbol["key.filepath"] as? String),
              let offset = symbol["key.offset"] as? Int64,
              let name = file.syntaxTree.token(at: AbsolutePosition(utf8Offset: Int(offset))) else { return false }
        if let parameter = name.parent?.as(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && parameter.modifiers.isEmpty &&
                !parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.inout) }
        }
        guard let binding = name.parent?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self)
        else { return false }
        return declaration.bindingSpecifier.tokenKind == .keyword(.let) &&
            declaration.attributes.isEmpty && declaration.modifiers.isEmpty
    }
}
