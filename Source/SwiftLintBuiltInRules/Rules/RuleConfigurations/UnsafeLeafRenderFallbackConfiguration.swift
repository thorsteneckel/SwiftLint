import SwiftLintCore

@AutoConfigParser
struct UnsafeLeafRenderFallbackConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "html_tag_usrs")
    private(set) var htmlTagUSRs = Set<String>()
    @ConfigurationElement(key: "html_text_encoder_usrs")
    private(set) var htmlTextEncoderUSRs = Set<String>()
    @ConfigurationElement(key: "unsafe_tag_protocol_usr")
    private(set) var unsafeTagProtocolUSR = ""
    @ConfigurationElement(key: "context_parameters_usr")
    private(set) var contextParametersUSR = ""
    @ConfigurationElement(key: "leafdata_string_property_usr")
    private(set) var leafDataStringPropertyUSR = ""
    @ConfigurationElement(key: "leafdata_string_factory_usr")
    private(set) var leafDataStringFactoryUSR = ""
}
