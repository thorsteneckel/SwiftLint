import SwiftLintCore
import SwiftSyntax

struct BlockingCooperativeCallRule: RestrictedSymbolRule {
    var configuration = BlockingCallConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "blocking_cooperative_call",
        name: "Blocking Cooperative Call",
        description: "Avoid blocking the main actor or a cooperative task with synchronous waits and I/O",
        rationale: """
            A synchronous sleep, process wait, or file operation can occupy the thread needed by other
            tasks or the interface. Suspend for delays and process completion. Use a suitable asynchronous
            API for network access and a dedicated I/O executor when a synchronous file API is required.
            A detached task also uses cooperative scheduling unless a different executor is selected.

            List additional blocking declarations and actionable alternatives under `additional_calls`.
            List wrappers that run their closure on a dedicated executor under `dedicated_executors`.
            Use resolved module-qualified declaration paths. A closure passed to an unknown callback
            has its own execution context.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    static func acceptsSymbolPath(componentCount: Int) -> Bool { componentCount >= 2 }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let alternatives = BlockingCallAlternatives(configured: configuration.additionalCalls.alternatives)
        let context = CooperativeExecutionContext(path: path, arguments: compilerArguments,
                                                  dedicatedExecutors: configuration.dedicatedExecutors)
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.calls.compactMap { call in
            guard let token = alternatives.target(of: call), context.contains(ExprSyntax(call)),
                  let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments),
                  let reason = alternatives.suggestion(for: call, symbol: symbol) else { return nil }
            let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: FunctionCallExprSyntax) { calls.append(node) }
    }
}
