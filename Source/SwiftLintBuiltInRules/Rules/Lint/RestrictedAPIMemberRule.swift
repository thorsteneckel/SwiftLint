import SwiftLintCore

struct RestrictedAPIMemberRule: RestrictedSymbolRule {
    var configuration = RestrictedAPIMemberConfiguration()

    private static let exampleConfig = ["members": ["Swift.String.count": "Track the required length separately"]]

    static let description = RuleDescription(
        identifier: "restricted_api_member",
        name: "Restricted API Member",
        description: "Use the configured alternative to a restricted API member",
        rationale: """
            Configure `members` as a mapping from a module-qualified declaration path to an alternative, for example
            `Foundation.ProcessInfo.environment: Read the injected environment`. Use the full Swift method name
            including argument labels, such as `MyKit.Client.send(_:to:)`. Overloads sharing that path use the
            same policy. The compiler identifies the declaration behind a named reference, including implicit
            member access. A local property with the same spelling can have a different declaration path.

            A migration adapter can document a narrow exception with `swiftlint:disable:next restricted_api_member`.
            The rule is inactive until members are configured.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            "func size(_ items: [Int]) -> Int { items.count }".asExample(configuration: exampleConfig),
            "struct Box { let count: Int }; let size = Box(count: 2).count".asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            "func size(_ value: String) -> Int { value.↓count }".asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    static func acceptsSymbolPath(componentCount: Int) -> Bool { componentCount >= 3 }

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        configuration.members.violations(
            in: file, compilerArguments: compilerArguments, severity: configuration.severity
        )
    }
}
