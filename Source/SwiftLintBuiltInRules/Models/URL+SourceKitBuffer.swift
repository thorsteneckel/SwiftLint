import Foundation
import SourceKittenFramework
import SwiftLintCore

extension URL {
    /// Check a proposed source edit in an isolated SourceKit document with the same basename and compiler inputs.
    func withTypeCheckedBuffer(
        contents: String, compilerArguments: [String], check: (URL, [String]) -> Bool
    ) -> Bool {
        guard compilerArguments.contains(filepath) else { return false }
        let virtual = deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            .appendingPathComponent(lastPathComponent)
        let path = virtual.filepath
        let inputs = compilerArguments.map { $0 == filepath ? path : $0 }
        let open = Request.customRequest(request: [
            "key.request": UID("source.request.editor.open"),
            "key.name": path,
            "key.sourcefile": path,
            "key.sourcetext": contents,
            "key.compilerargs": inputs,
        ])
        guard (try? open.sendIfNotDisabled()) != nil else { return false }
        defer {
            _ = try? Request.customRequest(request: [
                "key.request": UID("source.request.editor.close"),
                "key.name": path,
            ]).sendIfNotDisabled()
        }
        return virtual.passesSourceKitTypeChecking(compilerArguments: inputs) && check(virtual, inputs)
    }

    /// Reject ambiguous compiler input before checking a replacement for a new rule.
    func withSafelyTypeCheckedBuffer(
        contents: String, compilerArguments: [String], check: (URL, [String]) -> Bool
    ) -> Bool {
        guard filepath.hasPrefix("/"), compilerArguments.filter({ $0 == filepath }).count == 1,
              !compilerArguments.contains(where: {
                  $0 == "-filelist" || $0.hasPrefix("-filelist=") || $0.hasPrefix("@")
              })
        else { return false }
        let sourceFiles = compilerArguments.filter { $0.hasSuffix(".swift") }
        guard sourceFiles.allSatisfy({ $0.hasPrefix("/") }),
              Set(sourceFiles.map { URL(fileURLWithPath: $0).lastPathComponent }).count == sourceFiles.count else {
            return false
        }
        return withTypeCheckedBuffer(contents: contents, compilerArguments: compilerArguments, check: check)
    }

    /// Whether SourceKit returned diagnostics for this source without reporting a compiler error.
    func passesSourceKitTypeChecking(compilerArguments: [String]) -> Bool {
        let diagnostics = Request.customRequest(request: [
            "key.request": UID("source.request.diagnostics"),
            "key.name": filepath,
            "key.sourcefile": filepath,
            "key.compilerargs": compilerArguments,
        ])
        guard let response = try? diagnostics.sendIfNotDisabled(),
              let entries = response["key.diagnostics"] as? [[String: any SourceKitRepresentable]],
              !entries.contains(where: { $0["key.severity"]?.isEqualTo("source.diagnostic.severity.error") == true })
        else { return false }
        return true
    }
}
