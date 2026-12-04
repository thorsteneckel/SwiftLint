import Foundation
import SwiftLintCore

@AutoConfigParser
struct ConfusableScalarConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "allowed_words")
    private(set) var allowedWords = Set<String>()
    @ConfigurationElement(key: "allowed_scalars")
    private(set) var allowedScalars = Set<String>()
    @ConfigurationElement(key: "check_punctuation")
    private(set) var checkPunctuation = false
    @ConfigurationElement(key: "excluded_path_components")
    private(set) var excludedPathComponents = Set<String>()

    var scanner: UnicodeConfusableScanner {
        UnicodeConfusableScanner(allowedWords: allowedWords, allowedScalars: allowedScalars,
                                 checkPunctuation: checkPunctuation)
    }

    func excludes(_ file: SwiftLintFile) -> Bool {
        file.path?.pathComponents.contains(where: excludedPathComponents.contains) == true
    }
}
