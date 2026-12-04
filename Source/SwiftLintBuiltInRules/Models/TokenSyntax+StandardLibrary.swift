import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

extension TokenSyntax {
    /// Whether SourceKit resolves this reference to the named Swift standard library symbol.
    func refersToStandardLibrarySymbol(named name: String, in file: URL, compilerArguments: [String]) -> Bool {
        refersToSystemSymbol(named: name, inModules: ["Swift"], in: file, compilerArguments: compilerArguments)
    }

    /// Whether a selected system declaration has this name and comes from one of the specified modules.
    func refersToSystemSymbol(
        named name: String, inModules modules: Set<String>, in file: URL, compilerArguments: [String]
    ) -> Bool {
        let offset = ByteCount(positionAfterSkippingLeadingTrivia.utf8Offset)
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: offset, arguments: compilerArguments
        )
        guard let info = try? request.sendIfNotDisabled(), let module = info["key.modulename"] as? String
        else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true &&
            modules.contains(module) && info["key.name"]?.isEqualTo(name) == true
    }
}
