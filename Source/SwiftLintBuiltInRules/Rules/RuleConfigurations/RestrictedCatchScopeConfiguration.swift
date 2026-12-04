import SwiftLintCore

@AutoConfigParser
struct RestrictedCatchScopeConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "handlers")
    private(set) var handlers = [RestrictedErrorHandler]()
}

struct RestrictedErrorHandler: Equatable, Sendable, AcceptableByConfigurationElement {
    let function: String
    let types: Set<String>

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let item = value as? [String: Any], Set(item.keys) == ["function", "error_types"],
              let name = item["function"] as? String, name.contains("."), name.hasSuffix(")"),
              let types = item["error_types"] as? [String], !types.isEmpty,
              types.allSatisfy({ $0.contains(".") && !$0.hasPrefix(".") && !$0.hasSuffix(".") })
        else { throw .invalidConfiguration(ruleID: ruleID) }
        function = name
        self.types = Set(types)
    }

    func asOption() -> OptionType {
        .nest {
            "function" => .string(function)
            "error_types" => .list(types.sorted().map(OptionType.string))
        }
    }
}
