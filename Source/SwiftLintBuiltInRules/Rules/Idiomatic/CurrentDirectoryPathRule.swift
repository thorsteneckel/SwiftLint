import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct CurrentDirectoryPathRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "current_directory_path",
        name: "Current Directory Path",
        description: "Read the process working-directory path with FileManager and preserve its failure handling",
        rationale: """
            On Apple platforms, URL.currentDirectory().path and the path of a file URL formed from "." read
            the working directory. FileManager.default.currentDirectoryPath reads that path directly. If the
            current directory was removed, FileManager returns an empty string while the URL forms return ".".
            Read the path once per lookup and preserve that fallback. A standardized or percent-encoded path,
            an explicit base URL, a resource directory or the PWD environment variable has a different contract.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet current = FileManager.default.currentDirectoryPath",
            "import Foundation\nlet resource = Bundle.main.resourceURL?.path",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet current = ↓URL.currentDirectory().path"
                .asExample(testOnLinux: false, testOnWindows: false),
            "import Foundation\nlet current = ↓URL(fileURLWithPath: \".\").path"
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
        guard isAppleTarget(compilerArguments) else { return [] }
        let finder = WorkingDirectoryPaths(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.isFoundation(in: path, arguments: compilerArguments),
                  candidate.hasFileManager(bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Read Foundation.FileManager.default.currentDirectoryPath once " +
                                      "and use \".\" if it is empty")
        }
    }

    private func isAppleTarget(_ args: [String]) -> Bool {
        if let index = args.lastIndex(of: "-target") {
            guard index + 1 < args.count else { return false }
            return args[index + 1].split(separator: "-").dropFirst().first == "apple"
        }
        #if canImport(Darwin)
        return true
        #else
        return false
        #endif
    }
}

private struct WorkingDirectoryPath {
    let expression: MemberAccessExprSyntax
    let type: TokenSyntax
    let lookup: TokenSyntax
    let symbol: String

    func isFoundation(in path: URL, arguments: [String]) -> Bool {
        let modules = ["Foundation", "FoundationEssentials"]
        return [(type, ["URL"]), (lookup, ["URL", symbol]), (expression.declName.baseName, ["URL", "path"])]
            .allSatisfy { token, names in
                guard let actual = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components,
                      let module = actual.first, modules.contains(module) else { return false }
                return actual.dropFirst().elementsEqual(names)
            }
    }

    func hasFileManager(bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
        let direct = "Foundation.FileManager.default.currentDirectoryPath"
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= bytes.count,
              let property = Parser.parse(source: direct).statements.onlyElement?.item.as(MemberAccessExprSyntax.self)
        else { return false }
        let name = property.detached.with(\.leadingTrivia, .spaces(start)).declName.baseName
        var preview = bytes
        preview.replaceSubrange(start..<end, with: direct.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let resolved = ResolvedSymbolPath(at: name, in: file, compilerArguments: args)
            return resolved?.components == ["Foundation", "FileManager", "currentDirectoryPath"]
        }
    }
}

private final class WorkingDirectoryPaths: SyntaxVisitor {
    var candidates = [WorkingDirectoryPath]()

    override func visitPost(_ node: MemberAccessExprSyntax) {
        guard node.declName.baseName.text == "path", let call = node.base?.as(FunctionCallExprSyntax.self),
              !call.hasError, call.trailingClosure == nil else { return }
        if let lookup = call.calledExpression.as(MemberAccessExprSyntax.self),
           lookup.declName.baseName.text == "currentDirectory", call.arguments.isEmpty,
           let type = urlType(lookup.base) {
            candidates.append(WorkingDirectoryPath(expression: node, type: type, lookup: lookup.declName.baseName,
                                                   symbol: "currentDirectory()"))
            return
        }
        guard let type = urlType(call.calledExpression), let argument = call.arguments.onlyElement,
              let label = argument.label,
              argument.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "." else { return }
        let symbol: String
        switch label.text {
        case "fileURLWithPath": symbol = "init(fileURLWithPath:)"
        case "filePath": symbol = "init(filePath:directoryHint:relativeTo:)"
        default: return
        }
        candidates.append(WorkingDirectoryPath(expression: node, type: type, lookup: label, symbol: symbol))
    }

    private func urlType(_ expression: ExprSyntax?) -> TokenSyntax? {
        if let name = expression?.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "URL" { return name }
        guard let member = expression?.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "URL",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Foundation" else { return nil }
        return member.declName.baseName
    }
}
