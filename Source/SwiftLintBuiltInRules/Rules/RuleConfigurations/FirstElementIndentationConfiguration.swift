import SwiftLintCore

@AutoConfigParser
struct FirstElementIndentationConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "indentation_width", postprocessor: {
        if $0 < 1 {
            Issue.invalidConfiguration(ruleID: Parent.identifier).print()
            $0 = 4
        }
    })
    private(set) var indentationWidth = 4
    @ConfigurationElement(key: "check_parameters")
    private(set) var checkParameters = true
    @ConfigurationElement(key: "check_arguments")
    private(set) var checkArguments = true
}
