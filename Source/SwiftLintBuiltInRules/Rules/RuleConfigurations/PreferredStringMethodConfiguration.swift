import SwiftLintCore

@AutoConfigParser
struct PreferredStringMethodConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>.warning
    @ConfigurationElement(key: "method_pairs")
    private(set) var methodPairs = StringMethodPairs()
}

struct StringMethodPairs: Equatable, Sendable, AcceptableByConfigurationElement {
    struct Method: Equatable, Sendable {
        let path: String
        let name: String
        let labels: [String]

        init?(_ path: String?) {
            guard let path, !path.contains(where: \.isWhitespace) else { return nil }
            let components = path.split(separator: ".", omittingEmptySubsequences: false)
            guard components.count >= 3, components.allSatisfy(\.isNotEmpty), let last = components.last,
                  let paren = last.firstIndex(of: "("), last.last == ")" else { return nil }
            let base = last[..<paren]
            let parameters = last[last.index(after: paren)..<last.index(before: last.endIndex)]
            guard Self.identifier(base), parameters.isEmpty || parameters.last == ":" else { return nil }
            let labels = parameters.dropLast().split(separator: ":", omittingEmptySubsequences: false)
            guard parameters.isEmpty || labels.allSatisfy(Self.identifier) else { return nil }
            self.path = path
            name = String(base)
            self.labels = parameters.isEmpty ? [] : labels.map(String.init)
        }

        private static func identifier(_ text: Substring) -> Bool {
            guard let first = text.first, first == "_" || first.isLetter else { return false }
            return text.allSatisfy { $0 == "_" || $0.isNumber || $0.isLetter }
        }
    }

    struct Pair: Equatable, Sendable {
        let receiver: String
        let original: Method
        let preferred: Method
        let originalUSR: String?
        let preferredUSR: String?
    }

    private(set) var pairs = [Pair]()

    init() { /* Aliases require an explicit project contract. */ }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let rows = value as? [[String: String]] else { throw .invalidConfiguration(ruleID: ruleID) }
        let receivers = ["Swift.String", "Swift.Substring", "Foundation.NSString", "Foundation.NSMutableString"]
        let keys: Set<String> = ["receiver", "original", "preferred", "original_usr", "preferred_usr"]
        for row in rows {
            guard Set(row.keys).isSubset(of: keys), let receiver = row["receiver"], receivers.contains(receiver),
                  let original = Method(row["original"]), let preferred = Method(row["preferred"]),
                  original.labels.count == preferred.labels.count,
                  original.name != preferred.name || original.labels != preferred.labels,
                  [row["original_usr"], row["preferred_usr"]].compactMap(\.self).allSatisfy(\.isNotEmpty),
                  !pairs.contains(where: { pair in
                      pair.receiver == receiver && pair.original == original &&
                          (pair.originalUSR == nil || row["original_usr"] == nil ||
                              pair.originalUSR == row["original_usr"])
                  }) else { throw .invalidConfiguration(ruleID: ruleID) }
            pairs.append(Pair(receiver: receiver, original: original, preferred: preferred,
                              originalUSR: row["original_usr"], preferredUSR: row["preferred_usr"]))
        }
    }

    func asOption() -> OptionType {
        .list(pairs.map { pair in
            .nest {
                "receiver" => .string(pair.receiver)
                "original" => .string(pair.original.path)
                "preferred" => .string(pair.preferred.path)
                if let usr = pair.originalUSR {
                    "original_usr" => .string(usr)
                }
                if let usr = pair.preferredUSR {
                    "preferred_usr" => .string(usr)
                }
            }
        })
    }
}
