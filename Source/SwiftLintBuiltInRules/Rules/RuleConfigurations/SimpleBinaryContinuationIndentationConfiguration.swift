import SwiftLintCore

@AutoConfigParser  // swiftlint:disable:next type_name
struct SimpleBinaryContinuationIndentationConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "indentation_width", postprocessor: {
        if $0 < 1 {
            Issue.invalidConfiguration(ruleID: Parent.identifier).print()
            $0 = 4
        }
    })
    private(set) var indentationWidth = 4
}
