import SwiftLintCore
import SwiftSyntax

struct TimeoutCheckpointRule: AnalyzerRule {
    var configuration = TimeoutCheckpointConfiguration()

    private static let exampleWrapper = "s:4main12withDeadline_9operationySi_yyYaKXEtYaKF"

    static let description = RuleDescription(
        identifier: "timeout_checkpoint",
        name: "Timeout Cancellation Checkpoint",
        description: "Make long-running work inside a cooperative timeout respond to task cancellation",
        rationale: """
            A timeout that cancels a child task relies on the child to stop. Task.yield() can suspend the task
            without checking cancellation. Ignoring a thrown CancellationError and continuing the loop also
            leaves the timed operation running.

            Set timeout_wrapper_usrs to the precise SourceKit identifiers of async timeout functions whose
            only closure parameter is the final async operation. The rule checks directly unbounded loops.
            Projects can additionally register known synchronous uninterruptible_call_usrs or set
            minimum_iterations for literal integer ranges with unconditional integer work. The default of zero
            disables the bounded-loop check. Short unrelated work and closures with ambiguous ownership are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func withDeadline(_: Int, operation: () async throws -> Void) async rethrows { try await operation() }
            func work() async throws {
                try await withDeadline(10) {
                    while true {
                        try Task.checkCancellation()
                        await Task.yield()
                    }
                }
            }
            """.asExample(configuration: ["timeout_wrapper_usrs": [Self.exampleWrapper]]),
        ]),
        triggeringExamples: #examples([
            """
            func withDeadline(_: Int, operation: () async throws -> Void) async rethrows { try await operation() }
            func work() async {
                await withDeadline(10) {
                    ↓while true { await Task.yield() }
                }
            }
            """.asExample(configuration: ["timeout_wrapper_usrs": [Self.exampleWrapper]]),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.timeoutWrapperUSRs.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let finder = TimeoutCallVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.calls.isEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = TimeoutOperationSymbols(path: path, arguments: compilerArguments, types: types,
                                              config: configuration)
        return finder.calls.compactMap(symbols.operation).flatMap { closure in
            TimeoutOperationWork(symbols: symbols).findings(in: closure)
        }.map { token in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }
}

private final class TimeoutCallVisitor: SyntaxVisitor {
    var calls = [FunctionCallExprSyntax]()

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if node.trailingClosure != nil || node.arguments.last?.expression.is(ClosureExprSyntax.self) == true {
            calls.append(node)
        }
    }
}
