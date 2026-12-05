import SwiftLintCore

@AutoConfigParser
struct PublicDocCFieldOrderConfiguration: SeverityBasedRuleConfiguration {
    @AcceptableByConfigurationElement
    enum Field: String, CaseIterable {
        case parameters
        case returns
        case `throws`
    }

    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "order")
    private(set) var order: [Field] = [.parameters, .returns, .throws]

    func validate() throws(Issue) {
        guard order.count == Field.allCases.count, Set(order).count == order.count else {
            throw .invalidConfiguration(ruleID: Parent.identifier)
        }
    }
}
