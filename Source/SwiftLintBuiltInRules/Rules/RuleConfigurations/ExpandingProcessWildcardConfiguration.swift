import SwiftLintCore

@AutoConfigParser
struct ExpandingProcessWildcardConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "glob_options")
    private(set) var globOptions = [ProcessGlobOption]()
}

struct ProcessGlobOption: Equatable, Sendable, AcceptableByConfigurationElement {
    let executable: String
    let option: String

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let item = value as? [String: String], Set(item.keys) == ["executable", "option"],
              let executable = item["executable"], executable.hasPrefix("/"),
              let option = item["option"], option.hasPrefix("-"), option.count > 1
        else { throw .invalidConfiguration(ruleID: ruleID) }
        self.executable = executable
        self.option = option
    }

    func asOption() -> OptionType {
        .nest {
            "executable" => .string(executable)
            "option" => .string(option)
        }
    }
}
