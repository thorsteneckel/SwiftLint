import SwiftLintCore

struct OctalFilePermissionsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "octal_file_permissions",
        name: "Octal File Permissions",
        description: "Express the numeric file permissions in octal so that each permission group is visible",
        rationale: """
            Octal groups the bits for the owner, group and everyone else. For example, decimal 420 represents
            `0o644`, while decimal 644 represents `0o1204`. Check the intended permissions before changing
            either spelling. The suggested octal value preserves the number passed to the operating system.

            The analyzer checks literal arguments to POSIX file operations and FileManager's POSIX permissions
            attribute. Named flags and expressions can already document the individual permissions.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func configure(_ path: String) throws {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func configure(_ path: String) throws {
                try FileManager.default.setAttributes([.posixPermissions: ↓420], ofItemAtPath: path)
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !compilerArguments.isEmpty else {
            if let path = file.path {
                Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            }
            return []
        }
        return POSIXPermissionLiteral.find(in: file, arguments: compilerArguments).compactMap { mode in
            guard mode.value != 0, !mode.literal.text.hasPrefix("0o") else { return nil }
            let octal = String(mode.value, radix: 8)
            let location = Location(file: file, position: mode.literal.positionAfterSkippingLeadingTrivia)
            let reason = "Use 0o\(octal) to preserve the value of \(mode.literal.text) in \(mode.operation)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}
