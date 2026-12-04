import SwiftLintCore

@AutoConfigParser
struct IntegerParserConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "parser_functions")
    private(set) var parserFunctions = Set<String>()
}
