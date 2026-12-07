import SwiftLintCore

@AutoConfigParser
struct UnsafeLeafFragmentConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "html_tag_usrs")
    private(set) var htmlTagUSRs = [String]()
    @ConfigurationElement(key: "html_text_encoder_usrs")
    private(set) var htmlTextEncoderUSRs = [String]()
    @ConfigurationElement(key: "html_attribute_encoder_usrs")
    private(set) var htmlAttributeEncoderUSRs = [String]()
    @ConfigurationElement(key: "html_script_encoder_usrs")
    private(set) var htmlScriptEncoderUSRs = [String]()
    @ConfigurationElement(key: "external_context_usrs")
    private(set) var externalContextUSRs = [String]()
}
