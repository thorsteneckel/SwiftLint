import SwiftLintCore

@AutoConfigParser
struct SmallFileCompleteReadConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "maximum_file_size")
    private(set) var maximumFileSize = 65_536
}
