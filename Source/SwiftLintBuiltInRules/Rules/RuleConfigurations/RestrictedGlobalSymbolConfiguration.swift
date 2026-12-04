import SwiftLintCore

@AutoConfigParser
struct RestrictedGlobalSymbolConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "symbols")
    private(set) var symbols = ConfiguredSymbolAlternatives<Parent>()
    @ConfigurationElement(key: "consumer_modules")
    private(set) var consumerModules = Set<String>()

    func applies(to compilerArguments: [String]) -> Bool {
        guard !consumerModules.isEmpty else { return true }
        guard let index = compilerArguments.lastIndex(of: "-module-name"),
              let module = compilerArguments.dropFirst(index + 1).first else { return false }
        return consumerModules.contains(module)
    }
}
