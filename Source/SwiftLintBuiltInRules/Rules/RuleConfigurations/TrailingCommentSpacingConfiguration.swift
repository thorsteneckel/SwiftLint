import SwiftLintCore

@AutoConfigParser
struct TrailingCommentSpacingConfiguration: SeverityBasedRuleConfiguration {
    private static let defaultMinimumSpaces = 2

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(
        key: "minimum_spaces",
        postprocessor: {
            if $0 < 0 {
                Issue.invalidConfiguration(ruleID: Parent.identifier).print()
                $0 = Self.defaultMinimumSpaces
            }
        }
    )
    private(set) var minimumSpaces = 2
}
