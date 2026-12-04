import SwiftLintCore

struct FileManagerSymbolicLinkURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_manager_symbolic_link_url",
        name: "File Manager Symbolic Link URL",
        description: "Pass known local link and destination URLs directly to FileManager.createSymbolicLink",
        rationale: """
            Foundation's URL-based symbolic-link operation accepts both the link location and its destination.
            When the stored target comes from a known file URL's path, both overloads use that path. An explicitly
            relative link target has different relocation behavior and should remain relative.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            try FileManager.default.createSymbolicLink(atPath: "/tmp/current", withDestinationPath: "version-1")
            """,
            """
            import Foundation
            func link(_ item: URL, to target: URL) throws {
                try FileManager.default.createSymbolicLink(at: item, withDestinationURL: target)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let link = URL(fileURLWithPath: "link")
            let target = URL(fileURLWithPath: "file")
            try FileManager().↓createSymbolicLink(atPath: link.path, withDestinationPath: target.path)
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
            for: "createSymbolicLink", pathLabels: [("atPath", "at"), ("withDestinationPath", "withDestinationURL")],
            in: file, path: path, arguments: compilerArguments
        ).map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
