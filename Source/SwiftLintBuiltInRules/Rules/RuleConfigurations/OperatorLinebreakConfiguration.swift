import SwiftLintCore

@AutoConfigParser
struct OperatorLinebreakConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Position: String {
        case leading
        case trailing
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "binary_operator_position")
    private(set) var binaryOperatorPosition: Position = .leading
    @ConfigurationElement(key: "assignment_operator_position")
    private(set) var assignmentOperatorPosition: Position = .trailing
    @ConfigurationElement(key: "long_assignment_line_length")
    private(set) var longAssignmentLineLength: Int?

    func validate() throws(Issue) {
        guard let longAssignmentLineLength else { return }
        guard longAssignmentLineLength > 0, assignmentOperatorPosition == .trailing else {
            throw .invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
