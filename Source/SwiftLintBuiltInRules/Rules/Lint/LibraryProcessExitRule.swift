import SwiftLintCore
import SwiftSyntax

struct LibraryProcessExitRule: AnalyzerRule {
    var configuration = ProcessBoundaryConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "library_process_exit",
        name: "Library Process Exit",
        description: "Return an error or status to the process entry point instead of terminating the caller",
        rationale: """
            A library that calls `exit`, `_exit` or `_Exit` terminates the whole process, including its caller.
            Pass an error or a status back to the command entry point so it can choose the exit code.
            Set `consumer_modules` to the Swift module names of reusable targets to exempt tools and isolated
            test programs. With an empty list the analyzer checks the files where the rule is enabled.
            It skips `main.swift` and the body of an `@main` type's static entry method.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func run() -> Int32 { 1 }",
            "func run(_ exit: (Int) -> Void) { exit(1) }",
        ]),
        triggeringExamples: #examples([
            "import Darwin\nfunc stop() { Darwin.↓exit(1) }".asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard configuration.applies(to: path, compilerArguments: compilerArguments) else { return [] }
        let visitor = ProcessBoundaryVisitor(functionNames: ["exit", "_exit", "_Exit"])
        visitor.walk(file.syntaxTree)
        return visitor.references.compactMap { token in
            guard token.refersToSystemCFunction(in: path, compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }
}
