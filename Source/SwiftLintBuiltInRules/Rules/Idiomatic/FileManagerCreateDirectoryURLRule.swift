import SwiftLintCore

struct FileManagerCreateDirectoryURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_manager_create_directory_url",
        name: "File Manager Create Directory URL",
        description: "Pass a known local file URL directly when creating a directory with FileManager",
        rationale: """
            On Apple platforms, the two Foundation directory-creation methods take the same intermediate-directory
            flag and attributes. An existing file URL can be passed directly to the URL overload. Preserve the
            original flag and attributes, including computed expressions, permissions and error handling.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\ntry FileManager().createDirectory(atPath: \"dir\", withIntermediateDirectories: true)",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let url = URL(fileURLWithPath: "cache")
            try FileManager.default.↓createDirectory(atPath: url.path, withIntermediateDirectories: false)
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
        guard AppleCompilerTarget.matches(compilerArguments) else { return [] }
        return FileManagerURLArguments.positions(
            for: "createDirectory", additionalLabels: ["withIntermediateDirectories", "attributes"],
            in: file, path: path, arguments: compilerArguments
        ).map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
