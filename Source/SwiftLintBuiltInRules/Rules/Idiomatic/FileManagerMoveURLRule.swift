import SwiftLintCore

struct FileManagerMoveURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_manager_move_url",
        name: "File Manager Move URL",
        description: "Pass known local source and destination URLs directly to FileManager.moveItem(at:to:)",
        rationale: """
            Foundation's move operations accept URLs for both the source and destination. Converting both
            to paths just to call the path overload is unnecessary. The analyzer resolves both overloads and file
            URL origins. POSIX rename has different overwrite and cross-volume behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc f(_ a: URL, _ b: URL) throws { try FileManager().moveItem(at: a, to: b) }",
            "import Foundation\nlet path = \"from\"\ntry FileManager().moveItem(atPath: path, toPath: \"to\")",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let a = URL(fileURLWithPath: "source")
            let b = URL(fileURLWithPath: "target")
            try FileManager.default.↓moveItem(atPath: a.path, toPath: b.path)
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
            for: "moveItem", pathLabels: [("atPath", "at"), ("toPath", "to")],
            in: file, path: path, arguments: compilerArguments
        ).map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
