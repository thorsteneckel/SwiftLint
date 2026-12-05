import SwiftLintCore

@AutoConfigParser
struct SerialIndependentJobsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "independent_batches")
    private(set) var independentBatches = IndependentJobBatches()
}

struct IndependentJobBatches: Equatable, Sendable, AcceptableByConfigurationElement {
    private(set) var limits = [String: [String: Int]]()

    init() { /* Each batch and operation requires its own throughput contract. */ }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let batches = value as? [String: [String: Any]] else { throw .invalidConfiguration(ruleID: ruleID) }
        for (batch, operations) in batches {
            guard Self.isSymbol(batch), operations.isNotEmpty else { throw .invalidConfiguration(ruleID: ruleID) }
            for (operation, value) in operations {
                guard Self.isSymbol(operation), type(of: value) != Bool.self, let limit = value as? Int, limit > 1
                else { throw .invalidConfiguration(ruleID: ruleID) }
                limits[batch, default: [:]][operation] = limit
            }
        }
    }

    private static func isSymbol(_ name: String) -> Bool {
        guard !name.contains(where: \.isWhitespace) else { return false }
        if name.hasPrefix("s:") {
            return name.count > 2
        }
        let components = name.split(separator: ".", omittingEmptySubsequences: false)
        return components.count >= 2 && components.allSatisfy(\.isNotEmpty) && name.hasSuffix(")")
    }

    func asOption() -> OptionType {
        guard limits.isNotEmpty else { return .symbol("{}") }
        return .nest {
            for (batch, operations) in limits.sorted(by: { $0.key < $1.key }) {
                batch => .nest {
                    for (operation, limit) in operations.sorted(by: { $0.key < $1.key }) {
                        operation => .integer(limit)
                    }
                }
            }
        }
    }
}
