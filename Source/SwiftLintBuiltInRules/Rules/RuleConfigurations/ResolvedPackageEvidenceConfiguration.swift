import SwiftLintCore

@AutoConfigParser
struct ResolvedPackageEvidenceConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(
        .warning)
    @ConfigurationElement(key: "module")
    private(set) var module = ""
    @ConfigurationElement(key: "file")
    private(set) var file = ""
    @ConfigurationElement(key: "target")
    private(set) var target = ""
    @ConfigurationElement(key: "context")
    private(set) var context = ""
    @ConfigurationElement(key: "lockfile")
    private(set) var lockfile = ""
    @ConfigurationElement(key: "sha256")
    private(set) var sha256 = ""
    @ConfigurationElement(key: "identity")
    private(set) var identity = ""
    @ConfigurationElement(key: "location")
    private(set) var location = ""
    @ConfigurationElement(key: "advisory")
    private(set) var advisory = ""
    @ConfigurationElement(key: "lower")
    private(set) var lower = ""
    @ConfigurationElement(key: "upper")
    private(set) var upper = ""
    @ConfigurationElement(key: "exception_advisory")
    private(set) var exceptionAdvisory = ""
    @ConfigurationElement(key: "exception_context")
    private(set) var exceptionContext = ""
    @ConfigurationElement(key: "exception_file")
    private(set) var exceptionFile = ""
    @ConfigurationElement(key: "exception_target")
    private(set) var exceptionTarget = ""
    @ConfigurationElement(key: "exception_module")
    private(set) var exceptionModule = ""
    @ConfigurationElement(key: "exception_identity")
    private(set) var exceptionIdentity = ""
    @ConfigurationElement(key: "exception_location")
    private(set) var exceptionLocation = ""
}
