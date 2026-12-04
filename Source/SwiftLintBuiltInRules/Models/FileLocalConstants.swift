import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Follows compiler-resolved references to immutable initializers in the same source file.
struct FileLocalConstants {
    private var initializers = [Int: ExprSyntax]()

    mutating func record(_ declaration: VariableDeclSyntax) {
        guard declaration.bindingSpecifier.tokenKind == .keyword(.let), declaration.attributes.isEmpty else { return }
        for binding in declaration.bindings {
            if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
               let value = binding.initializer?.value {
                initializers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = value
            }
        }
    }

    func value(
        of expression: ExprSyntax, in file: URL, arguments: [String], visited: inout Set<Int>
    ) -> ExprSyntax? {
        var current = expression
        while let identifier = current.as(DeclReferenceExprSyntax.self)?.baseName {
            let referenceOffset = ByteCount(identifier.positionAfterSkippingLeadingTrivia)
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: file.filepath, offset: referenceOffset, arguments: arguments
            )
            guard let reference = try? request.sendIfNotDisabled(),
                  file.matchesSourceKitFilePath(reference["key.filepath"] as? String),
                  let offset = reference["key.offset"] as? Int64,
                  visited.insert(Int(offset)).inserted, let value = initializers[Int(offset)] else { return nil }
            current = value
        }
        return current
    }
}
