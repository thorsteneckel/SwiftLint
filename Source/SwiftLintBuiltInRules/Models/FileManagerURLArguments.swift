import Foundation
import SwiftLintCore
import SwiftSyntax

/// Finds proven local URL arguments converted to paths for a corresponding Foundation FileManager overload.
enum FileManagerURLArguments {
    typealias PathLabel = (path: String, url: String)

    static func positions(
        for method: String,
        pathLabels: [PathLabel] = [("atPath", "at")],
        additionalLabels: [String] = [],
        in file: SwiftLintFile,
        path: URL,
        arguments: [String]
    ) -> [AbsolutePosition] {
        let finder = PathArguments(method: method, pathLabels: pathLabels)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: arguments)
        let bytes = Array(file.contents.utf8)
        func signature(_ labels: [String]) -> String {
            method + "(" + (labels + additionalLabels).map { $0 + ":" }.joined() + ")"
        }
        let original = signature(pathLabels.map(\.path))
        let proposed = signature(pathLabels.map(\.url))
        return finder.candidates.compactMap { candidate in
            guard symbols.isFoundation(candidate.method, owner: .manager, matching: { $0 == original }),
                  symbols.isKnownManager(candidate.manager, constants: finder.constants),
                  candidate.parameters.allSatisfy({ parameter in
                      symbols.isFoundation(parameter.property, owner: .url, matching: { $0 == "path" }) &&
                          symbols.isLocalURL(parameter.url, constants: finder.constants)
                  }), candidate.resolves(proposed, bytes: bytes, path: path, arguments: arguments) else { return nil }
            return candidate.method.positionAfterSkippingLeadingTrivia
        }
    }
}

private struct FileURLParameter {
    let label: TokenSyntax
    let replacement: String
    let url: ExprSyntax
    let property: TokenSyntax

    /// Replace the path suffixes with spaces so that cursor positions elsewhere in the source stay valid.
    func apply(to bytes: inout [UInt8]) -> Bool {
        let start = label.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = label.endPositionBeforeTrailingTrivia.utf8Offset
        let suffixStart = url.endPositionBeforeTrailingTrivia.utf8Offset
        let suffixEnd = property.endPositionBeforeTrailingTrivia.utf8Offset
        let keep = start + replacement.utf8.count
        guard keep <= end, end <= suffixStart, suffixEnd <= bytes.count else { return false }
        bytes.replaceSubrange(start..<keep, with: replacement.utf8)
        bytes.replaceSubrange(keep..<end, with: repeatElement(32, count: end - keep))
        bytes.replaceSubrange(suffixStart..<suffixEnd, with: repeatElement(32, count: suffixEnd - suffixStart))
        return true
    }
}

private struct FileManagerPathCall {
    let manager: ExprSyntax
    let method: TokenSyntax
    let parameters: [FileURLParameter]

    func resolves(_ name: String, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        var preview = bytes
        guard parameters.allSatisfy({ $0.apply(to: &preview) }), let source = String(bytes: preview, encoding: .utf8)
        else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            FoundationFileSymbols(path: file, arguments: args).isFoundation(method, owner: .manager) { $0 == name }
        }
    }
}

private final class PathArguments: SyntaxVisitor {
    let method: String
    let pathLabels: [FileManagerURLArguments.PathLabel]
    var candidates = [FileManagerPathCall]()
    var constants = FileLocalConstants()

    init(method: String, pathLabels: [FileManagerURLArguments.PathLabel]) {
        self.method = method
        self.pathLabels = pathLabels
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil,
              let access = node.calledExpression.as(MemberAccessExprSyntax.self), let manager = access.base,
              access.declName.baseName.text == method else { return }
        let parameters = zip(node.arguments, pathLabels).compactMap { argument, expected -> FileURLParameter? in
            guard let label = argument.label, label.text == expected.path,
                  let property = argument.expression.as(MemberAccessExprSyntax.self),
                  property.declName.baseName.text == "path", let url = property.base else { return nil }
            return FileURLParameter(label: label, replacement: expected.url,
                                    url: url, property: property.declName.baseName)
        }
        guard !parameters.isEmpty, parameters.count == pathLabels.count else { return }
        candidates.append(FileManagerPathCall(manager: manager, method: access.declName.baseName,
                                              parameters: parameters))
    }
}
