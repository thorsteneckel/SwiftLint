import SwiftLintCore

@AutoConfigParser
struct SyntaxKindGroupConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "adopt_groups")
    private(set) var adoptGroups = Set<String>()

    func validate() throws(Issue) {
        let supported = ["DeclSyntax", "ExprSyntax", "PatternSyntax", "StmtSyntax", "TypeSyntax"]
        guard adoptGroups.isSubset(of: supported) else { throw .invalidConfiguration(ruleID: Parent.identifier) }
    }
}
