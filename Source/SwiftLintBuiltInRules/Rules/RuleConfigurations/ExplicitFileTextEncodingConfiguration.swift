import Foundation
import SwiftLintCore

@AutoConfigParser
struct ExplicitFileTextEncodingConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "utf8_extensions", postprocessor: { extensions in
        extensions = Set(extensions.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased() })
            .subtracting([""])
    })
    private(set) var utf8Extensions = Set<String>()
}
