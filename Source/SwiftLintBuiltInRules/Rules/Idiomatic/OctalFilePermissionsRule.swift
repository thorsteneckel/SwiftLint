import SwiftLintCore
import SwiftParser
import SwiftSyntax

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
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let permissions = POSIXPermissionArgument.find(in: file.syntaxTree, at: path, arguments: compilerArguments) {
            $0.is(IntegerLiteralExprSyntax.self)
        }
        return permissions.compactMap { mode in
            guard let integer = mode.expression.as(IntegerLiteralExprSyntax.self),
                  !integer.literal.text.hasPrefix("0o"), let value = integer.representedLiteralValue,
                  (1...0o7777).contains(value) else { return nil }
            let octal = String(value, radix: 8)
            let location = Location(file: file, position: integer.literal.positionAfterSkippingLeadingTrivia)
            let reason = "Use 0o\(octal) to preserve the value of \(integer.literal.text) in \(mode.operation)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}
