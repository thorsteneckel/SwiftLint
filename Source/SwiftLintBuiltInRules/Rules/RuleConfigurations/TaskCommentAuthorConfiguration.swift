import SwiftLintCore

@AutoConfigParser
struct TaskCommentAuthorConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Marker: String {
        case todo = "TODO"
        case fixme = "FIXME"
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "markers")
    private(set) var markers: [Marker] = []
}
