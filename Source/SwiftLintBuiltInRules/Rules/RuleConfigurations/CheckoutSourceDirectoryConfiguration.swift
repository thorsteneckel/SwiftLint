import SwiftLintCore

@AutoConfigParser
struct CheckoutSourceDirectoryConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "checkout_modules")
    private(set) var checkoutModules = Set<String>()
}
