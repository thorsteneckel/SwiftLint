import SwiftLintCore

@AutoConfigParser
struct ExternalWebNavigationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "restricted_decider_usrs")
    private(set) var restrictedDeciderUSRs = Set<String>()

    func validate() throws(Issue) {
        guard restrictedDeciderUSRs.allSatisfy({
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
