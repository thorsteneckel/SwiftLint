import SwiftLintCore
import SwiftSyntax

struct BlockingEventLoopCallRule: RestrictedSymbolRule {
    var configuration = BlockingCallConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "blocking_event_loop_call",
        name: "Blocking Event Loop Call",
        description: "Avoid blocking a SwiftNIO event loop with synchronous waits and I/O",
        rationale: """
            Channel handlers and event-loop tasks share their execution thread with other channels.
            Offload synchronous I/O to an appropriate thread pool and deliver its result through the
            event loop. Use scheduled tasks for timers. A callback name alone does not establish that
            the code runs on an event loop. The analyzer checks SwiftNIO's protocol requirement.

            The rule recognizes SwiftNIO handler methods and the closure submitted to execute, submit,
            or scheduleTask. It treats nested callbacks as separate execution contexts. Configure project
            wrappers and their alternatives under `additional_calls`. Use `dedicated_executors` for explicitly
            exempt submission functions, with their full module-qualified declaration paths.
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
        let context = NIOEventLoopContext(path: path, arguments: compilerArguments,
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
