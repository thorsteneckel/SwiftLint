import SwiftLintCore

@AutoConfigParser
struct VaporFluentWritableFieldsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "model_usr")
    private(set) var modelUSR = ""
    @ConfigurationElement(key: "request_content_usr")
    private(set) var requestContentUSR = ""
    @ConfigurationElement(key: "decode_usr")
    private(set) var decodeUSR = ""
    @ConfigurationElement(key: "save_usr")
    private(set) var saveUSR = ""
    @ConfigurationElement(key: "request_database_usr")
    private(set) var requestDatabaseUSR = ""
    @ConfigurationElement(key: "safe_override_field_usrs")
    private(set) var safeOverrideFieldUSRs = Set<String>()
    @ConfigurationElement(key: "standard_decoder_model_usrs")
    private(set) var standardDecoderModelUSRs = Set<String>()
    @ConfigurationElement(key: "decoded_fields_after_hooks")
    private(set) var decodedFieldsAfterHooks = Set<String>()
    @ConfigurationElement(key: "vapor_post_usrs")
    private(set) var vaporPostUSRs = Set<String>()
    @ConfigurationElement(key: "bulk_database_keys")
    private(set) var bulkDatabaseKeys = Set<String>()
    @ConfigurationElement(key: "bulk_allowed_keys")
    private(set) var bulkAllowedKeys = Set<String>()
    @ConfigurationElement(key: "allowed_fields")
    private(set) var allowedFields = Set<String>()
}
