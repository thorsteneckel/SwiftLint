import SwiftLintCore

@AutoConfigParser
struct ConcatenatedTarReaderConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "archive_modules")
    private(set) var archiveModules: Set<String> = ["CArchive"]
    @ConfigurationElement(key: "bounded_readers")
    private(set) var boundedReaders = [BoundedTarReader]()
}

struct BoundedTarReader: Equatable, Sendable, AcceptableByConfigurationElement {
    let function: String
    let maximumBytes: Int

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let row = value as? [String: Any], Set(row.keys) == ["function", "maximum_bytes"],
              let function = row["function"] as? String, function.contains("."), function.hasSuffix(")"),
              let maximum = row["maximum_bytes"] as? Int, maximum > 0
        else { throw .invalidConfiguration(ruleID: ruleID) }
        self.function = function
        maximumBytes = maximum
    }

    func asOption() -> OptionType {
        .nest {
            "function" => .string(function)
            "maximum_bytes" => .integer(maximumBytes)
        }
    }
}
