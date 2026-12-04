import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Verify that the optional Date and each Foundation declaration survive the proposed source edit.
struct FileURLDatePreview {
    let file: FoundationFileSymbols
    let bytes: [UInt8]

    func verify(
        _ name: String,
        from url: ExprSyntax,
        suppressingErrors: Bool,
        replacing range: Range<Int>,
        returns: Bool
    ) -> Bool {
        let operation = suppressingErrors ? "try? " : "try "
        let input = url.trimmedDescription
        let query = "\(operation)\(input).resourceValues(forKeys: [.\(name)Key]).\(name)"
        guard range.upperBound <= bytes.count,
              let item = Parser.parse(source: query).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let prefix = returns ? "return " : ""
        let position = range.lowerBound + prefix.utf8.count
        let proposed = item.detached.with(\.leadingTrivia, .spaces(position))
        var preview = bytes
        preview.replaceSubrange(range, with: (prefix + query).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard revised[proposed] == "Swift.Optional<Foundation.Date>" else { return false }
            let offset = position + operation.utf8.count + input.utf8.count
            let tokens = proposed.tokens(viewMode: .sourceAccurate).filter {
                $0.positionAfterSkippingLeadingTrivia.utf8Offset >= offset
            }
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            guard let read = tokens.first(where: { $0.text == "resourceValues" }),
                  symbols.isFoundation(read, owner: .url, matching: { $0 == "resourceValues(forKeys:)" }),
                  let key = tokens.first(where: { $0.text == name + "Key" }),
                  let value = tokens.first(where: { $0.text == name }) else { return false }
            return key.refersToSystemSymbol(named: key.text, inModules: ["Foundation.NSURL", "Foundation"],
                                            in: path, compilerArguments: args) &&
                value.refersToSystemSymbol(named: name, inModules: ["Foundation", "FoundationEssentials"],
                                           in: path, compilerArguments: args)
        }
    }
}
