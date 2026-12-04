import SwiftLintCore

struct ConstantBooleanConditionConfiguration: SeverityBasedRuleConfiguration {
    typealias Parent = ConstantBooleanConditionRule

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "checks_while_false")
    private(set) var checksWhileFalse = false

    mutating func apply(configuration: Any) throws(Issue) {
        var updated = self
        try updated.applyInPlace(configuration: configuration)
        self = updated
    }

    private mutating func applyInPlace(configuration: Any) throws(Issue) {
        guard let dictionary = configuration as? [String: Any] else {
            try severityConfiguration.apply(configuration: configuration)
            return
        }
        if dictionary["severity"] != nil || dictionary["checks_while_false"] == nil {
            try severityConfiguration.apply(configuration: dictionary)
        }
        if let value = dictionary["checks_while_false"] {
            try checksWhileFalse.apply(value, ruleID: Parent.identifier)
        }
    }
}
