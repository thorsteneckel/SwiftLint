import Foundation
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
    @ConfigurationElement(key: "allowed_handles")
    private(set) var allowedHandles = [String]()
    @ConfigurationElement(key: "handle_pattern")
    private(set) var handlePattern = ""
    @ConfigurationElement(key: "ticket_patterns")
    private(set) var ticketPatterns = [String]()

    func validate() throws(Issue) {
        guard handlePattern.isEmpty || (try? NSRegularExpression(pattern: "\\A(?:\(handlePattern))\\z")) != nil,
              ticketPatterns.allSatisfy({ (try? NSRegularExpression(pattern: "\\A(?:\($0))\\z")) != nil }),
              allowedHandles.allSatisfy({ handle in
                  let name = handle.hasPrefix("@") ? handle.dropFirst() : handle[...]
                  return !name.isEmpty && !name.contains(where: { $0.isWhitespace || $0 == "@" })
              }) else { throw .invalidConfiguration(ruleID: Parent.identifier) }
    }
}
