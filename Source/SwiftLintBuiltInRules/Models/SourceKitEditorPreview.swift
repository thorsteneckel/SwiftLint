import Foundation
import SourceKittenFramework
import SwiftLintCore

/// Type-check modified source in a separate in-memory editor with the file's original compilation arguments.
/// The virtual path retains the original basename, including the special role of main.swift.
enum SourceKitEditorPreview {
    static func verify(
        _ source: String,
        replacing file: URL,
        compilerArguments: [String],
        check: (URL, [String]) -> Bool
    ) -> Bool {
        guard compilerArguments.contains(file.filepath) else { return false }
        let document = file.deletingLastPathComponent()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
            .appending(path: file.lastPathComponent, directoryHint: .notDirectory)
        let arguments = compilerArguments.map { $0 == file.filepath ? document.filepath : $0 }
        let open = Request.customRequest(request: [
            "key.request": UID("source.request.editor.open"),
            "key.name": document.filepath,
            "key.sourcefile": document.filepath,
            "key.compilerargs": arguments,
            "key.syntactic_only": 1,
            "key.enablesyntaxmap": 0,
            "key.enablesubstructure": 0,
            "key.enablesyntaxtree": 0,
            "key.sourcetext": source,
        ])
        guard (try? open.sendIfNotDisabled()) != nil else { return false }
        defer {
            _ = try? Request.customRequest(request: [
                "key.request": UID("source.request.editor.close"),
                "key.name": document.filepath,
            ]).sendIfNotDisabled()
        }
        return check(document, arguments)
    }
}
