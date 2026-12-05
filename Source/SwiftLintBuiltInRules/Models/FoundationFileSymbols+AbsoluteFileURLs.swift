import Foundation
import SwiftParser
import SwiftSyntax

extension FoundationFileSymbols {
    /// Model a known absolute file URL without consulting the filesystem for its directory hint.
    func absoluteFileURLs(for url: ExprSyntax, constants: FileLocalConstants) -> [URL]? {
        guard isLocalURL(url, constants: constants) else { return nil }
        var bindings = Set<Int>()
        guard let source = constants.value(of: url, in: path, arguments: arguments, visited: &bindings),
              let first = source.as(FunctionCallExprSyntax.self)?.arguments.first, let label = first.label?.text,
              ["filePath", "fileURLWithPath"].contains(label) else { return nil }
        var names = Set<Int>()
        let value = constants.value(of: first.expression, in: path, arguments: arguments, visited: &names)
        guard let literal = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              literal.utf8.first == 47 else { return nil }
        // Avoid filesystem lookups while considering either outcome of a directory hint.
        if label == "filePath" {
            return [URL.DirectoryHint.isDirectory, .notDirectory].map { URL(filePath: literal, directoryHint: $0) }
        }
        return [URL(fileURLWithPath: literal, isDirectory: true), URL(fileURLWithPath: literal, isDirectory: false)]
    }
}
