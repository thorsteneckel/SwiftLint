import SwiftLintCore

@AutoConfigParser
struct TimeoutCheckpointConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "timeout_wrapper_usrs")
    private(set) var timeoutWrapperUSRs = Set<String>()
    @ConfigurationElement(key: "uninterruptible_call_usrs")
    private(set) var uninterruptibleCallUSRs = Set<String>()
    @ConfigurationElement(key: "minimum_iterations")
    private(set) var minimumIterations = 0

    func validate() throws(Issue) {
        let identifiers = timeoutWrapperUSRs.union(uninterruptibleCallUSRs)
        guard minimumIterations >= 0, identifiers.allSatisfy({
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
