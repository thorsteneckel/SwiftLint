import SwiftLintCore
import SwiftSyntax

struct EventSourcePollingLoopRule: RestrictedSymbolRule {
    var configuration = EventSourcePollingLoopConfiguration()

    private static let exampleConfig = ["event_sources": ["main.Source.ready": "Source.events"]]

    static let description = RuleDescription(
        identifier: "event_source_polling_loop",
        name: "Event Source Polling Loop",
        description: "Observe a project's event sequence instead of polling its readiness with a fixed delay",
        rationale: """
            Configure `event_sources` with the declaration path of an application-owned Boolean readiness
            property or parameterless function and the event sequence offered by that source. A while loop
            that only sleeps for a positive constant between checks can observe updates late or miss them.

            When subscribing, choose a buffering limit, decide which intermediate events may be dropped,
            and stop observing when the consuming task is cancelled. Polling an external system or using a
            changing backoff is outside this check. The rule does not rewrite the loop.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            protocol Source: AnyObject {
                var ready: Bool { get }
                var events: AsyncStream<Int> { get }
            }
            func wait(_ source: any Source) async throws {
                while !source.ready { try await Task.sleep(nanoseconds: 0) }
            }
            """.asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            """
            protocol Source: AnyObject {
                var ready: Bool { get }
                var events: AsyncStream<Int> { get }
            }
            func wait(_ source: any Source) async throws {
                ↓while !source.ready { try await Task.sleep(nanoseconds: 10_000_000) }
            }
            """.asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    static func acceptsSymbolPath(componentCount: Int) -> Bool { componentCount >= 2 }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let sources = configuration.eventSources.alternatives
        guard let path = file.path, sources.isNotEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let sleep = StandardTaskSleep(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.loops.compactMap { loop in
            guard let call = sleepCall(in: loop),
                  let condition = loop.conditions.onlyElement?.condition.as(ExprSyntax.self),
                  let token = readinessReference(condition, in: sleep),
                  let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments),
                  let alternative = sources[symbol.components.joined(separator: ".")],
                  sleep.exceeds(0, call: call) else { return nil }
            let location = Location(file: file, position: loop.whileKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location,
                                  reason: "Observe `\(alternative)` for changes to this event source")
        }
    }

    private func sleepCall(in loop: WhileStmtSyntax) -> FunctionCallExprSyntax? {
        guard let expression = loop.body.statements.onlyElement?.item.as(ExprSyntax.self) else { return nil }
        let attempt = expression.as(TryExprSyntax.self)?.expression ?? expression
        guard let call = attempt.as(AwaitExprSyntax.self)?.expression.as(FunctionCallExprSyntax.self),
              call.calledExpression.lastToken(viewMode: .sourceAccurate)?.text == "sleep" else { return nil }
        return call
    }

    private func readinessReference(_ expression: ExprSyntax, in context: StandardTaskSleep) -> TokenSyntax? {
        var current = expression
        while true {
            if let awaited = current.as(AwaitExprSyntax.self) {
                current = awaited.expression
            } else if let prefix = current.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!",
                      ResolvedSymbolPath(at: prefix.operator, in: context.path, compilerArguments: context.arguments,
                                         requiringSystem: true)?.components.first == "Swift" {
                current = prefix.expression
            } else {
                break
            }
        }
        if let call = current.as(FunctionCallExprSyntax.self) {
            guard call.arguments.isEmpty, call.trailingClosure == nil else { return nil }
            current = call.calledExpression
        }
        return current.as(MemberAccessExprSyntax.self)?.declName.baseName ??
            current.as(DeclReferenceExprSyntax.self)?.baseName
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var loops = [WhileStmtSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: WhileStmtSyntax) { loops.append(node) }
    }
}
