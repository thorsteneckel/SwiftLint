import SwiftLintCore

@AutoConfigParser
struct TestOnlyPackageProductConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<TestOnlyPackageProductRule>(.warning)
    @ConfigurationElement(key: "test_only_products")
    private(set) var testOnlyProducts = Set<String>()
    @ConfigurationElement(key: "root_package_paths")
    private(set) var rootPackagePaths: Set<String> = ["."]
}
