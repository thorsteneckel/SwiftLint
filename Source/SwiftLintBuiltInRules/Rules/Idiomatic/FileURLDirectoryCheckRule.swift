import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FileURLDirectoryCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_directory_check",
        name: "File URL Directory Check",
        description: "Read directory resource values from a freshly resolved local file URL",
        rationale: """
            FileManager's directory out parameter follows symbolic links. A file URL's directory resource value
            describes the item itself and may already be cached. The analyzer recognizes URLs explicitly resolved
            immediately before the check. It keeps a false fallback for Boolean predicates and preserves nil for
            inaccessible or unresolved symbolic links when the caller distinguishes missing items from files.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func isDirectory(_ path: String) -> Bool {
                var flag: ObjCBool = false
                return FileManager.default.fileExists(atPath: path, isDirectory: &flag) && flag.boolValue
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func isDirectory() -> Bool {
                let url = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
                var flag: ObjCBool = false
                return ↓FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) && flag.boolValue
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree else { return [] }
        let finder = DirectoryCheckVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.resolves(symbols, constants: finder.constants, types: types),
                  candidate.resolvesReplacement(symbols, bytes: bytes) else { return nil }
            let reason = candidate.returnsOptional
                ? "Read isDirectory and isSymbolicLink resource values, returning nil on failure or an unresolved link"
                : "Read the resolved URL's isDirectory resource value, returning false on failure"
            let location = Location(file: file, position: candidate.query.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension FileURLDirectoryPredicate {
    func resolvesReplacement(_ file: FoundationFileSymbols, bytes: [UInt8]) -> Bool {
        let begin = (precedingQuery ?? result.positionAfterSkippingLeadingTrivia).utf8Offset
        let prefix = precedingQuery == nil ? "" : "return "
        let start = begin + prefix.utf8.count
        let end = result.endPositionBeforeTrailingTrivia.utf8Offset
        let url = url.trimmedDescription
        let expression = returnsOptional
            ? "(try? \(url).resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])).flatMap { " +
                "$0.isSymbolicLink == true ? nil : $0.isDirectory }"
            : "(try? \(url).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true"
        guard end <= bytes.count,
              let item = Parser.parse(source: expression).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let proposed = item.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(begin..<end, with: (prefix + expression).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard revised[proposed] == resultType else { return false }
            let file = FoundationFileSymbols(path: path, arguments: args)
            // Exclude the original URL expression, which may contain a similarly named reference.
            let position = start + "(try? ".utf8.count + url.utf8.count
            let tokens = proposed.tokens(viewMode: .sourceAccurate).filter {
                $0.positionAfterSkippingLeadingTrivia.utf8Offset >= position
            }
            guard let read = tokens.first(where: { $0.text == "resourceValues" }),
                  file.isFoundation(read, owner: .url, matching: { $0 == "resourceValues(forKeys:)" })
            else { return false }
            return matchesResourceAccess(tokens, path: path, arguments: args)
        }
    }

    private func matchesResourceAccess(_ tokens: [TokenSyntax], path: URL, arguments: [String]) -> Bool {
        func matches(_ name: String, _ symbol: String, _ modules: Set<String>) -> Bool {
            guard let token = tokens.first(where: { $0.text == name }) else { return false }
            return token.refersToSystemSymbol(named: symbol, inModules: modules, in: path, compilerArguments: arguments)
        }
        let keys: Set<String> = ["Foundation.NSURL", "Foundation"]
        let foundation: Set<String> = ["Foundation", "FoundationEssentials"]
        guard matches("isDirectoryKey", "isDirectoryKey", keys), matches("isDirectory", "isDirectory", foundation),
              matches("==", "==(_:_:)", ["Swift"]) else { return false }
        return !returnsOptional || (matches("flatMap", "flatMap(_:)", ["Swift"]) &&
            matches("isSymbolicLinkKey", "isSymbolicLinkKey", keys) &&
            matches("isSymbolicLink", "isSymbolicLink", foundation))
    }
}

private final class DirectoryCheckVisitor: SyntaxVisitor {
    var candidates = [FileURLDirectoryPredicate]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: ReturnStmtSyntax) {
        if let candidate = FileURLDirectoryPredicate(node) {
            candidates.append(candidate)
        }
    }
}
