import SwiftLintCore

struct FileURLSymbolicLinkCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_symbolic_link_check",
        name: "File URL Symbolic Link Check",
        description: "Use the isSymbolicLink resource value when a fresh file URL is available",
        rationale: """
            Foundation exposes the kind of a filesystem item as a URL resource value. This check reads
            only isSymbolicLinkKey and preserves an explicitly optional result or false fallback.
            It queries the URL for the item itself and does not resolve a symbolic link. A newly constructed,
            unshared URL keeps a previous caller's cached metadata out of the result.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func check(_ path: String) -> Bool {
                let value = try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
                return value == .typeSymbolicLink
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func check() -> Bool {
                let url = URL(fileURLWithPath: "/tmp/example")
                let type = try? ↓FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
                return type == .typeSymbolicLink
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
        let query = FileAttributeTypeResource(attribute: "typeSymbolicLink", resource: "isSymbolicLink")
        return query.positions(in: file, compilerArguments: compilerArguments).map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
