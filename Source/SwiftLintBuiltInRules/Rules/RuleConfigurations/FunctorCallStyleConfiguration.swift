import SwiftLintCore

@AutoConfigParser
struct FunctorCallStyleConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "prefer_explicit")
    private(set) var preferExplicit = false

    typealias Parent = FunctorCallStyleRule
}
