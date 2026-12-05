import SwiftLintCore

@AutoConfigParser
struct ExternalProcessArgumentConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "external_parameters")
    private(set) var externalParameters = [ConfiguredInputParameter]()
    @ConfigurationElement(key: "allowed_arguments")
    private(set) var allowedArguments = [ApprovedProcessArgument]()
}

struct ApprovedProcessArgument: Equatable, Sendable, AcceptableByConfigurationElement {
    let executable: String
    let index: Int

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let item = value as? [String: Any], Set(item.keys) == ["executable", "index"],
              let executable = item["executable"] as? String, executable.hasPrefix("/"),
              let index = item["index"] as? Int, index >= 0 else { throw .invalidConfiguration(ruleID: ruleID) }
        self.executable = executable
        self.index = index
    }

    func asOption() -> OptionType {
        .nest {
            "executable" => .string(executable)
            "index" => .integer(index)
        }
    }
}
