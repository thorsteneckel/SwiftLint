import SwiftLintCore
import SwiftParser
import SwiftSyntax

@AutoConfigParser
struct PredicateMethodNameConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)

    @ConfigurationElement(key: "method_names")
    private(set) var methodNames = PredicateNames()
}

struct PredicateNames: Equatable, Sendable, AcceptableByConfigurationElement {
    let names: [String: String]

    init() { names = [:] }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let names = value as? [String: String] else { throw .invalidConfiguration(ruleID: ruleID) }
        for (original, preferred) in names {
            let path = original.split(separator: ".", omittingEmptySubsequences: false)
            let parsed = Parser.parse(source: "func " + preferred + "() {}")
            guard path.count >= 2, path.allSatisfy({ !$0.isEmpty }), original.last == ")", original.contains("("),
                  !original.contains(where: \.isWhitespace), !parsed.hasError,
                  let function = parsed.statements.onlyElement?.item.as(FunctionDeclSyntax.self),
                  function.name.text.utf8.elementsEqual(preferred.utf8),
                  function.name.tokenKind == .identifier(preferred)
            else { throw .invalidConfiguration(ruleID: ruleID) }
        }
        self.names = names
    }

    func asOption() -> OptionType {
        guard !names.isEmpty else { return .symbol("{}") }
        return .nest {
            for (original, preferred) in names.sorted(by: { $0.key < $1.key }) {
                original => .string(preferred)
            }
        }
    }
}
