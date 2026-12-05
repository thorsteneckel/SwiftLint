import SwiftLintCore

@AutoConfigParser
struct InexactIntegerMetricConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "exact_arguments")
    private(set) var exactArguments = [ExactIntegerArgument]()
}

struct ExactIntegerArgument: Equatable, Sendable, AcceptableByConfigurationElement {
    let function: String
    let label: String

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let item = value as? [String: String], Set(item.keys) == ["function", "label"],
              let function = item["function"], function.contains("."), function.hasSuffix(")"),
              let label = item["label"], !label.isEmpty else { throw .invalidConfiguration(ruleID: ruleID) }
        self.function = function
        self.label = label
    }

    func asOption() -> OptionType {
        .nest {
            "function" => .string(function)
            "label" => .string(label)
        }
    }
}
