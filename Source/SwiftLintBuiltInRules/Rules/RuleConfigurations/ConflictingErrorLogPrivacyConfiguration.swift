import SwiftLintCore

@AutoConfigParser
struct ConflictingErrorLogPrivacyConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "handled_error_function_usrs")
    private(set) var handledErrorFunctionUSRs = Set<String>()

    func validate() throws(Issue) {
        guard handledErrorFunctionUSRs.allSatisfy({
            ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
        }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
