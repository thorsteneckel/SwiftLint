import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Validate a client-side replacement using the Algorithms module available to the original target.
struct SwiftAlgorithmsContext {
    let file: SwiftLintFile
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes

    init?(file: SwiftLintFile, arguments: [String]) {
        let imports = Imports(viewMode: .sourceAccurate)
        imports.walk(file.syntaxTree)
        guard imports.hasAlgorithms, let path = file.path,
              path.passesSourceKitTypeChecking(compilerArguments: arguments) else { return nil }
        self.file = file
        self.path = path
        self.arguments = arguments
        types = SourceKitExpressionTypes(file: path, compilerArguments: arguments)
    }

    func sameImmutableLocal(_ first: TokenSyntax, _ second: TokenSyntax) -> Bool {
        guard first.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments),
              let usr = Self.symbol(at: first.positionAfterSkippingLeadingTrivia.utf8Offset,
                                    in: path, arguments: arguments)?.symbolIdentifier else { return false }
        return Self.symbol(at: second.positionAfterSkippingLeadingTrivia.utf8Offset,
                           in: path, arguments: arguments)?.symbolIdentifier == usr
    }

    func verify(
        replacing range: Range<Int>,
        with new: String,
        check: (URL, [String], Int) -> Bool
    ) -> Bool {
        var bytes = Array(file.contents.utf8)
        bytes.replaceSubrange(range, with: new.utf8)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) {
            check($0, $1, range.lowerBound)
        }
    }

    private final class Imports: SyntaxVisitor {
        var hasAlgorithms = false

        override func visitPost(_ node: ImportDeclSyntax) {
            if node.path.first?.name.text == "Algorithms" {
                hasAlgorithms = true
            }
        }
    }

    static func symbol(at offset: Int, in file: URL, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}

extension SyntaxProtocol {
    /// Byte range of a source expression or condition list for an Algorithms rewrite preview.
    var algorithmsRange: Range<Int> {
        positionAfterSkippingLeadingTrivia.utf8Offset..<endPositionBeforeTrailingTrivia.utf8Offset
    }
}
