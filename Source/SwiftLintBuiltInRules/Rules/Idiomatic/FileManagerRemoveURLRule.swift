import SwiftLintCore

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
        return FileManagerURLArguments.positions(
            for: "removeItem", in: file, path: path, arguments: compilerArguments
        ).map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
