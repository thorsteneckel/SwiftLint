import SwiftLintCore

struct TaskDescriptionConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "checks_empty_author_marker")
    private(set) var checksEmptyAuthorMarker = false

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
        if dictionary["severity"] != nil || dictionary["checks_empty_author_marker"] == nil {
            try severityConfiguration.apply(configuration: dictionary)
        }
        if let value = dictionary["checks_empty_author_marker"] {
            try checksEmptyAuthorMarker.apply(value, ruleID: Parent.identifier)
        }
    }
}
