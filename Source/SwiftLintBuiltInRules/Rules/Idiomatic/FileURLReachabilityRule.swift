import SwiftLintCore
import SwiftSyntax

struct FileURLReachabilityRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_reachability",
        name: "File URL Reachability",
        description: "Use checkResourceIsReachable for a status check that explicitly includes symbolic links",
        rationale: """
            On Darwin, FileManager.fileExists follows a symbolic link while URL reachability can include the
            link itself even if its target is absent. This analyzer recognizes an independent Boolean status
            explicitly accepting either an existing target or a symbolic link. It preserves false on failure.
            Reading the destination text of a link has a separate permission requirement.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func reachable() -> Bool {
                let url = URL(fileURLWithPath: "/tmp/example")
                return FileManager.default.fileExists(atPath: url.path) ↓||
                    (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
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
        let finder = ReachabilityVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.resolves(file: symbols, constants: finder.constants, types: types),
                  candidate.verify(bytes: bytes, file: symbols) else { return nil }
            let position = candidate.operation.positionAfterSkippingLeadingTrivia
            let reason = "Read the file URL's reachability with (try? " + candidate.exists.url.trimmedDescription +
                ".checkResourceIsReachable()) == true"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }
}

private final class ReachabilityVisitor: SyntaxVisitor {
    var candidates = [FileURLReachabilityStatus]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: ReturnStmtSyntax) {
        if let candidate = FileURLReachabilityStatus(node) {
            candidates.append(candidate)
        }
    }
}
