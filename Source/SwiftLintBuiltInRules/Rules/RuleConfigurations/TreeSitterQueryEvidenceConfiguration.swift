import SwiftLintCore

@AutoConfigParser
struct TreeSitterQueryEvidenceConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "evidence_path")
    private(set) var evidencePath = ""
    @ConfigurationElement(key: "grammar")
    private(set) var grammar = ""
    @ConfigurationElement(key: "grammar_revision")
    private(set) var grammarRevision = ""
    @ConfigurationElement(key: "runtime_revision")
    private(set) var runtimeRevision = ""
    @ConfigurationElement(key: "grammar_abi")
    private(set) var grammarABI = 0
    @ConfigurationElement(key: "query_initializer_usr")
    private(set) var queryInitializerUSR = ""
    @ConfigurationElement(key: "language_initializer_usr")
    private(set) var languageInitializerUSR = ""
    @ConfigurationElement(key: "grammar_factory_usr")
    private(set) var grammarFactoryUSR = ""
    @ConfigurationElement(key: "data_initializer_usr")
    private(set) var dataInitializerUSR = ""
}
