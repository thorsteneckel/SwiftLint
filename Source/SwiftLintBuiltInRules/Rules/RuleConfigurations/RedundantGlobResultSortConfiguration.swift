import SwiftLintCore

@AutoConfigParser
struct RedundantGlobResultSortConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "glob_sources")
    private(set) var globSources = GlobSourcePairs()
}

struct GlobSourcePairs: Equatable, Sendable, AcceptableByConfigurationElement {
    let entries: [String: String]

    init() { entries = [:] }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let entries = value as? [String: String] else { throw .invalidConfiguration(ruleID: ruleID) }
        for (wrapper, source) in entries {
            guard wrapper != source, [wrapper, source].allSatisfy({ name in
                name.contains(".") && name.contains("(") && name.hasSuffix(":)") &&
                    !name.contains(where: \.isWhitespace)
            }), source.hasSuffix("flags:)") else { throw .invalidConfiguration(ruleID: ruleID) }
        }
        self.entries = entries
    }

    func asOption() -> OptionType {
        guard !entries.isEmpty else { return .symbol("{}") }
        return .nest {
            for (wrapper, source) in entries.sorted(by: { $0.key < $1.key }) {
                wrapper => .string(source)
            }
        }
    }
}
