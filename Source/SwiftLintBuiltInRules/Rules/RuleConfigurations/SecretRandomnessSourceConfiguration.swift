import SwiftLintCore

@AutoConfigParser
struct SecretRandomnessSourceConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "secret_inputs")
    private(set) var secretInputs = Set<String>()
    @ConfigurationElement(key: "approved_generator_types")
    private(set) var approvedGeneratorTypes = Set<String>()
    @ConfigurationElement(key: "deterministic_generator_types")
    private(set) var deterministicGeneratorTypes = Set<String>()

    func validate() throws(Issue) {
        let types = approvedGeneratorTypes.union(deterministicGeneratorTypes)
        guard approvedGeneratorTypes.isDisjoint(with: deterministicGeneratorTypes),
              types.allSatisfy({ $0.contains(".") && !$0.contains(where: \.isWhitespace) }),
              secretInputs.allSatisfy({ ConfiguredCallInput($0) != nil })
        else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }
}
