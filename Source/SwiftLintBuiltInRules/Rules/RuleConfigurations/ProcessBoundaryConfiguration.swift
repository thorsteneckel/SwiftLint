import Foundation
import SwiftLintCore

@AutoConfigParser
struct ProcessBoundaryConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "consumer_modules")
    private(set) var consumerModules = Set<String>()

    func applies(to file: URL, compilerArguments: [String]) -> Bool {
        guard file.lastPathComponent != "main.swift" else { return false }
        guard !consumerModules.isEmpty else { return true }
        guard let index = compilerArguments.lastIndex(of: "-module-name"),
              let module = compilerArguments.dropFirst(index + 1).first else { return false }
        return consumerModules.contains(module)
    }
}
