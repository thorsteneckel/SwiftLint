import SwiftLintCore

@AutoConfigParser
struct SuspiciousCharacterSetTrimConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<SuspiciousCharacterSetTrimRule>(.warning)
    @ConfigurationElement(key: "allowed_character_sets")
    private(set) var allowedCharacterSets = Set<String>()
}
