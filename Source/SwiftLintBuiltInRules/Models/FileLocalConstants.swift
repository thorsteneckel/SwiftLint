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

    mutating func record(_ binding: OptionalBindingConditionSyntax) {
        guard binding.bindingSpecifier.tokenKind == .keyword(.let),
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let value = binding.initializer?.value else { return }
        initializers[name.positionAfterSkippingLeadingTrivia.utf8Offset] = value
    }

    func value(
        of expression: ExprSyntax, in file: URL, arguments: [String], visited: inout Set<Int>
    ) -> ExprSyntax? {
        var current = expression
        while let identifier = current.as(DeclReferenceExprSyntax.self)?.baseName {
            guard let binding = initializer(for: identifier, in: file, arguments: arguments),
                  visited.insert(binding.offset).inserted else { return nil }
            current = binding.expression
        }
        return current
    }

    func initializer(
        for reference: TokenSyntax, in file: URL, arguments: [String]
    ) -> (offset: Int, expression: ExprSyntax)? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(reference.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              file.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64, let expression = initializers[Int(offset)] else { return nil }
        return (Int(offset), expression)
    }
}
