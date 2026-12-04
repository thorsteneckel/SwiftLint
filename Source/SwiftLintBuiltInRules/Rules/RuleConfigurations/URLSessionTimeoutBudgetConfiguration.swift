import SwiftLintCore

@AutoConfigParser
struct URLSessionTimeoutBudgetConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "client_budgets")
    private(set) var clientBudgets = URLSessionTimeoutBudgets()
}

struct URLSessionTimeoutBudgets: Equatable, Sendable, AcceptableByConfigurationElement {
    struct Budget: Equatable, Sendable {
        let requestIdle: Double?
        let resource: Double?
    }

    private(set) var byClient = [String: Budget]()

    init() { /* No budget is assumed for an unconfigured client. */ }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let entries = value as? [[String: Any]] else { throw .invalidConfiguration(ruleID: ruleID) }
        for entry in entries {
            guard Set(entry.keys).isSubset(of: ["client", "request_idle_seconds", "resource_seconds"]),
                  let client = entry["client"] as? String, client.contains("."),
                  client.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }),
                  byClient[client] == nil else { throw .invalidConfiguration(ruleID: ruleID) }
            let request = try Self.seconds(entry["request_idle_seconds"], ruleID: ruleID)
            let resource = try Self.seconds(entry["resource_seconds"], ruleID: ruleID)
            guard request != nil || resource != nil else { throw .invalidConfiguration(ruleID: ruleID) }
            byClient[client] = Budget(requestIdle: request, resource: resource)
        }
    }

    private static func seconds(_ value: Any?, ruleID: String) throws(Issue) -> Double? {
        guard let value else { return nil }
        guard type(of: value) != Bool.self else { throw .invalidConfiguration(ruleID: ruleID) }
        let seconds = try Double(fromAny: value, context: ruleID)
        guard seconds.isFinite, seconds > 0 else { throw .invalidConfiguration(ruleID: ruleID) }
        return seconds
    }

    func asOption() -> OptionType {
        .list(byClient.sorted { $0.key < $1.key }.map { name, budget in
            .nest {
                "client" => .string(name)
                if let idle = budget.requestIdle {
                    "request_idle_seconds" => .float(idle)
                }
                if let resource = budget.resource {
                    "resource_seconds" => .float(resource)
                }
            }
        })
    }
}
