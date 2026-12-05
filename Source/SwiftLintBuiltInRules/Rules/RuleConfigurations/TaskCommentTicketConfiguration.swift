import SwiftLintCore

@AutoConfigParser
struct TaskCommentTicketConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "ticket_prefixes")
    private(set) var ticketPrefixes = [String]()

    func validate() throws(Issue) {
        guard ticketPrefixes.allSatisfy({ prefix in
            guard let first = prefix.utf8.first, (65...90).contains(first) else { return false }
            return prefix.utf8.dropFirst().allSatisfy { (65...90).contains($0) || (48...57).contains($0) }
        }) else {
            throw .invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
