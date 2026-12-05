import SwiftLintCore

@AutoConfigParser
struct KeyGenerationProfileConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "minimum_rsa_bits")
    private(set) var minimumRSABits = 2048
    @ConfigurationElement(key: "minimum_ec_bits")
    private(set) var minimumECBits = 256
    @ConfigurationElement(key: "minimum_symmetric_bits")
    private(set) var minimumSymmetricBits = 128

    func validate() throws(Issue) {
        guard minimumRSABits >= 0, minimumECBits >= 0, minimumSymmetricBits >= 0 else {
            throw Issue.invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
