import SwiftLintCore

struct RestrictedGlobalSymbolRule: RestrictedSymbolRule {
    var configuration = RestrictedGlobalSymbolConfiguration()

    private static let exampleConfig = ["symbols": ["Swift.print(_:separator:terminator:)": "the injected logger"]]

    static let description = RuleDescription(
        identifier: "restricted_global_symbol",
        name: "Restricted Global Symbol",
        description: "Use the configured dependency for a restricted module-level symbol",
        rationale: """
            Configure `symbols` with declaration paths and suggested alternatives, such as
            `AppServices.now(): the injected clock`. Use `consumer_modules` to apply the policy only in selected
            compiler modules. An empty module list applies the configured restrictions to every analyzed module.
            An empty symbol map disables the check.

            The compiler resolves each value reference. A local variable, method, or test double with the same
            spelling has its own identity. Keep adapter and test modules out of the selected list, or document
            an individual adapter call with `swiftlint:disable:next restricted_global_symbol`.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            #"func write(_ print: (String) -> Void) { print("okay") }"#.asExample(configuration: exampleConfig),
            #"func write() { Swift.print("okay") }"#.asExample(),
        ],
        triggeringExamples: [
            #"func write() { ↓print("ready") }"#.asExample(configuration: exampleConfig),
            #"func write() { Swift.↓print("ready") }"#.asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    static func acceptsSymbolPath(componentCount: Int) -> Bool { componentCount == 2 }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isEmpty || configuration.applies(to: compilerArguments) else { return [] }
        return configuration.symbols.violations(
            in: file, compilerArguments: compilerArguments, severity: configuration.severity
        )
    }
}
