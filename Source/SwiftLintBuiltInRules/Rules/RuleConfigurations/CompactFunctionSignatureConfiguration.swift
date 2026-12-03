import SwiftLintCore

@AutoConfigParser
struct CompactFunctionSignatureConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "max_line_length", postprocessor: {
        if $0 < 1 {
            Issue.invalidConfiguration(ruleID: Parent.identifier).print()
            $0 = 120
        }
    })
    private(set) var maxLineLength = 120
}
