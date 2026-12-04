import Foundation
import SourceKittenFramework
import SwiftLintCore

extension URL {
    /// Whether SourceKit returned diagnostics for this source without reporting a compiler error.
    func passesSourceKitTypeChecking(compilerArguments: [String]) -> Bool {
        let diagnostics = Request.customRequest(request: [
            "key.request": UID("source.request.diagnostics"), "key.name": filepath, "key.sourcefile": filepath,
            "key.compilerargs": compilerArguments,
        ])
        guard let response = try? diagnostics.sendIfNotDisabled(),
              let entries = response["key.diagnostics"] as? [[String: any SourceKitRepresentable]],
              !entries.contains(where: { $0["key.severity"]?.isEqualTo("source.diagnostic.severity.error") == true })
        else { return false }
        return true
    }
}
