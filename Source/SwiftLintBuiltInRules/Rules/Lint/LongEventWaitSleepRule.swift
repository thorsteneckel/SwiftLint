import SwiftLintCore
import SwiftSyntax

struct LongEventWaitSleepRule: AnalyzerRule {
    var configuration = LongEventWaitSleepConfiguration()

    private static let exampleConfig = ["event_wait_functions": ["main.wait()"]]

    static let description = RuleDescription(
        identifier: "long_event_wait_sleep",
        name: "Long Event Wait Sleep",
        description: "Wait for an event with a cancellable signal or an asynchronous sequence",
        rationale: """
            Configure the resolved paths of functions intended to wait for events in `event_wait_functions`,
            for example `App.Listener.waitForChange()`. A fixed Task.sleep in one of these functions is
            reported when its constant duration exceeds `minimum_seconds` (86,400 by default).
            An event can arrive before that timeout or much later. Subscribe to the event when possible.

            Absolute deadlines, explicitly supplied clocks and sleeps in nested functions or closures are
            outside this check. A function with a real time-based scheduling requirement can be omitted
            from the configured list.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            "func wait() async throws { try await Task.sleep(nanoseconds: 10_000_000) }"
                .asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            "func wait() async throws { try await Task.↓sleep(nanoseconds: UInt64.max) }"
                .asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, configuration.eventWaitFunctions.isNotEmpty,
              let threshold = UInt64(exactly: configuration.minimumSeconds) else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let sleep = StandardTaskSleep(path: path, arguments: compilerArguments, constants: visitor.constants)
        var functions = [AbsolutePosition: Bool]()
        return visitor.calls.compactMap { call in
            guard let function = enclosingFunction(call) else { return nil }
            let position = function.name.positionAfterSkippingLeadingTrivia
            if functions[position] == nil {
                let symbol = ResolvedSymbolPath(at: function.name, in: path, compilerArguments: compilerArguments)
                functions[position] = symbol.map {
                    configuration.eventWaitFunctions.contains($0.components.joined(separator: "."))
                } ?? false
            }
            guard functions[position] == true, sleep.exceeds(threshold, call: call),
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia))
        }
    }

    private func enclosingFunction(_ call: FunctionCallExprSyntax) -> FunctionDeclSyntax? {
        var ancestor = call.parent
        while let node = ancestor {
            if let function = node.as(FunctionDeclSyntax.self) {
                return function
            }
            if node.is(ClosureExprSyntax.self) || node.is(AccessorDeclSyntax.self) ||
                node.is(InitializerDeclSyntax.self) || node.is(DeinitializerDeclSyntax.self) {
                return nil
            }
            ancestor = node.parent
        }
        return nil
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if node.calledExpression.lastToken(viewMode: .sourceAccurate)?.text == "sleep" {
                calls.append(node)
            }
        }
    }
}
