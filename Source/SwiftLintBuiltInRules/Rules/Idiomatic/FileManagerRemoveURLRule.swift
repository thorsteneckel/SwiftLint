import Foundation
import SwiftLintCore
import SwiftSyntax

struct FileManagerRemoveURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_manager_remove_url",
        name: "File Manager Remove URL",
        description: "Pass a known local file URL directly to FileManager.removeItem(at:)",
        rationale: """
            On Apple platforms, Foundation's path and URL removal methods accept files, symbolic links and directories.
            When a known local file URL is converted to a path just for this call, pass the URL directly.
            The rule resolves both overloads, the manager and the file URL origin. Operations such as POSIX
            unlink that reject directories have a different contract.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc clean(_ path: String) throws { try FileManager().removeItem(atPath: path) }",
            "import Foundation\nfunc remove(_ url: URL) throws { try FileManager.default.removeItem(at: url) }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet u = URL(fileURLWithPath: \"x\")\ntry FileManager().↓removeItem(atPath: u.path)"
                .asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments) else { return [] }
        let finder = Removals(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard symbols.isFoundation(candidate.method, owner: .manager, matching: { $0 == "removeItem(atPath:)" }),
                  symbols.isFoundation(candidate.pathProperty, owner: .url, matching: { $0 == "path" }),
                  symbols.isKnownManager(candidate.manager, constants: finder.constants),
                  symbols.isLocalURL(candidate.url, constants: finder.constants),
                  candidate.hasURLOverload(bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let position = candidate.method.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private struct FileRemoval {
    let manager: ExprSyntax
    let method: TokenSyntax
    let label: TokenSyntax
    let url: ExprSyntax
    let pathProperty: TokenSyntax

    func hasURLOverload(bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let start = label.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = label.endPositionBeforeTrailingTrivia.utf8Offset
        let suffixStart = url.endPositionBeforeTrailingTrivia.utf8Offset
        let suffixEnd = pathProperty.endPositionBeforeTrailingTrivia.utf8Offset
        guard start + 2 <= end, end <= suffixStart, suffixEnd <= bytes.count else { return false }
        var preview = bytes
        // Leave the source offsets fixed when changing atPath to at and removing the path property.
        preview.replaceSubrange((start + 2)..<end, with: repeatElement(32, count: end - start - 2))
        preview.replaceSubrange(suffixStart..<suffixEnd, with: repeatElement(32, count: suffixEnd - suffixStart))
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            FoundationFileSymbols(path: file, arguments: args).isFoundation(method, owner: .manager) {
                $0 == "removeItem(at:)"
            }
        }
    }
}

private final class Removals: SyntaxVisitor {
    var candidates = [FileRemoval]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil, let arg = node.arguments.onlyElement,
              let label = arg.label, label.text == "atPath",
              let method = node.calledExpression.as(MemberAccessExprSyntax.self), let manager = method.base,
              method.declName.baseName.text == "removeItem",
              let property = arg.expression.as(MemberAccessExprSyntax.self), property.declName.baseName.text == "path",
              let url = property.base else { return }
        candidates.append(FileRemoval(manager: manager, method: method.declName.baseName, label: label,
                                      url: url, pathProperty: property.declName.baseName))
    }
}
