import SwiftLintCore
import SwiftSyntax

struct NonAtomicTemporaryNameRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "non_atomic_temporary_name",
        name: "Non-atomic Temporary Name",
        description: "Create a temporary file atomically and keep its file descriptor",
        rationale: """
            The C function mktemp returns a candidate name without creating the file. The result can become
            stale before the next operation. When a file is required, use mkstemp or another exclusive creation
            API and perform I/O through its returned descriptor. Use mkdtemp when creating a directory.
            Choosing a UUID helps avoid name collisions but does not reserve a file.

            The analyzer resolves direct calls to the system declaration, including those in an executable's
            entry point. The replacement depends on who owns the file or directory and when it is cleaned up.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func use(_ mktemp: (String) -> String) { _ = mktemp(\"fixture\") }",
        ]),
        triggeringExamples: #examples([
            """
            import Darwin
            func name(_ buffer: UnsafeMutablePointer<CChar>) { _ = Darwin.↓mktemp(buffer) }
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
        let visitor = ProcessBoundaryVisitor(functionNames: ["mktemp"], skippingEntryPoint: false)
        visitor.walk(file.syntaxTree)
        return visitor.references.compactMap { name in
            guard name.refersToSystemCFunction(in: path, compilerArguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}
