import SwiftLintCore
import SwiftSyntax

struct UncheckedProcessOutcomeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unchecked_process_outcome",
        name: "Unchecked Process Outcome",
        description: "Check the completed process before reporting success or returning a fixed exit status",
        rationale: """
            Process.run() reports launch failures. waitUntilExit() only waits; a process can still exit with a
            nonzero status or terminate because of a signal. A helper that promises command success or an exit
            status should check terminationReason and terminationStatus under that command's accepted policy.
            Some tools use nonzero statuses as normal results. Keep handlers, wrappers and launch-only contracts.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func commandSucceeded(_ program: URL) throws -> Bool {
                let child = Process()
                child.executableURL = program
                try child.run()
                child.waitUntilExit()
                return child.terminationReason == .exit && [0, 1].contains(child.terminationStatus)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func commandSucceeded(_ program: URL) throws -> Bool {
                let child = Process()
                child.executableURL = program
                try child.run()
                child.↓waitUntilExit()
                return true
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
        let finder = FinishedProcessVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(constants: finder.constants, types: types, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = candidate.ignoresLaunchError
                ? "Handle launch errors and check the completed process against the accepted termination policy"
                : "Check the completed process against the accepted termination policy before reporting success"
            let position = candidate.wait.declName.baseName.positionAfterSkippingLeadingTrivia
            let location = Location(file: file, position: position)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private final class FinishedProcessVisitor: SyntaxVisitor {
    var candidates = [FinishedProcessOutcome]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionDeclSyntax) {
        if let match = FinishedProcessOutcome(node) {
            candidates.append(match)
        }
    }
}
