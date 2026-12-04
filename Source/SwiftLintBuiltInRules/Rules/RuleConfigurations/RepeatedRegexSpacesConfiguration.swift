import SwiftLintCore

@AutoConfigParser
struct RepeatedRegexSpacesConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "minimum_spaces", postprocessor: { $0 = max($0, 2) })
    private(set) var minimumSpaces = 2
}
