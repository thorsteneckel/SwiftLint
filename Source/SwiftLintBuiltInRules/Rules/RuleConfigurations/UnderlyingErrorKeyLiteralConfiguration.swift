import SwiftLintCore

@AutoConfigParser
struct UnderlyingErrorKeyLiteralConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "cause_preserving_function_usrs")
    private(set) var causePreservingFunctionUSRs = Set<String>()

    func validate() throws(Issue) {
        guard causePreservingFunctionUSRs.allSatisfy({
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
