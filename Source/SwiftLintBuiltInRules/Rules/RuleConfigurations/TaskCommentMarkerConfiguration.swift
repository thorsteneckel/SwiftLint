import SwiftLintCore

@AutoConfigParser
struct TaskCommentMarkerConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Marker: String, CaseIterable {
        case todo = "TODO"
        case fixme = "FIXME"
        case xxx = "XXX"
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allowed_markers")
    private(set) var allowedMarkers: [Marker] = [.todo]
}
