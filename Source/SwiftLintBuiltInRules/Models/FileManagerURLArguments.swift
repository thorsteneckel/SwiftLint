import Foundation
import SwiftLintCore
import SwiftSyntax

/// Finds a proven local file URL whose path is passed to the corresponding Foundation FileManager overload.
enum FileManagerURLArguments {
    static func positions(
        for method: String, additionalLabels: [String] = [], in file: SwiftLintFile, path: URL, arguments: [String]
    ) -> [AbsolutePosition] {
        let finder = PathArguments(method: method)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: arguments)
        let bytes = Array(file.contents.utf8)
        let labels = additionalLabels.map { $0 + ":" }.joined()
        let original = "\(method)(atPath:\(labels))"
        let proposed = "\(method)(at:\(labels))"
        return finder.candidates.compactMap { candidate in
            guard symbols.isFoundation(candidate.method, owner: .manager, matching: { $0 == original }),
                  symbols.isFoundation(candidate.pathProperty, owner: .url, matching: { $0 == "path" }),
                  symbols.isKnownManager(candidate.manager, constants: finder.constants),
                  symbols.isLocalURL(candidate.url, constants: finder.constants),
                  candidate.resolves(proposed, bytes: bytes, path: path, arguments: arguments) else { return nil }
            return candidate.method.positionAfterSkippingLeadingTrivia
        }
    }
}

private struct FileManagerPathArgument {
    let manager: ExprSyntax
    let method: TokenSyntax
    let label: TokenSyntax
    let url: ExprSyntax
    let pathProperty: TokenSyntax

    func resolves(_ name: String, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = label.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = label.endPositionBeforeTrailingTrivia.utf8Offset
        let suffixStart = url.endPositionBeforeTrailingTrivia.utf8Offset
        let suffixEnd = pathProperty.endPositionBeforeTrailingTrivia.utf8Offset
        guard start + 2 <= end, end <= suffixStart, suffixEnd <= bytes.count else { return false }
        var preview = bytes
        // Preserve the source offsets when changing atPath to at and removing the path property.
        preview.replaceSubrange((start + 2)..<end, with: repeatElement(32, count: end - start - 2))
        preview.replaceSubrange(suffixStart..<suffixEnd, with: repeatElement(32, count: suffixEnd - suffixStart))
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            FoundationFileSymbols(path: file, arguments: args).isFoundation(method, owner: .manager) { $0 == name }
        }
    }
}

private final class PathArguments: SyntaxVisitor {
    let method: String
    var candidates = [FileManagerPathArgument]()
    var constants = FileLocalConstants()

    init(method: String) {
        self.method = method
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil, let arg = node.arguments.first,
              let label = arg.label, label.text == "atPath",
              let access = node.calledExpression.as(MemberAccessExprSyntax.self), let manager = access.base,
              access.declName.baseName.text == method,
              let property = arg.expression.as(MemberAccessExprSyntax.self), property.declName.baseName.text == "path",
              let url = property.base else { return }
        candidates.append(FileManagerPathArgument(manager: manager, method: access.declName.baseName, label: label,
                                                  url: url, pathProperty: property.declName.baseName))
    }
}
