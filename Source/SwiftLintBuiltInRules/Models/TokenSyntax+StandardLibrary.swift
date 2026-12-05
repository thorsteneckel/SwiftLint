import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

extension TokenSyntax {
    /// Whether SourceKit resolves this reference to the named Swift standard library symbol.
    func refersToStandardLibrarySymbol(named name: String, in file: URL, compilerArguments: [String]) -> Bool {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: offset, arguments: compilerArguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true &&
            info["key.modulename"]?.isEqualTo("Swift") == true && info["key.name"]?.isEqualTo(name) == true
    }
}
