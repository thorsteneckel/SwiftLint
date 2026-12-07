import SwiftLintCore

@AutoConfigParser
struct ExplicitParsingRadixConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "binary_parameter_usrs")
    private(set) var binaryParameterUSRs = [String]()
    @ConfigurationElement(key: "octal_parameter_usrs")
    private(set) var octalParameterUSRs = [String]()
    @ConfigurationElement(key: "hexadecimal_parameter_usrs")
    private(set) var hexadecimalParameterUSRs = [String]()

    func radix(for usr: String) -> Int? {
        let matches = [(2, binaryParameterUSRs), (8, octalParameterUSRs), (16, hexadecimalParameterUSRs)]
            .filter { $0.1.contains(usr) }
        return matches.count == 1 ? matches.first?.0 : nil
    }
}
