import SwiftLintCore

@AutoConfigParser
struct RestrictedKVCKeyConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "restricted_keys")
    private(set) var restrictedKeys = Set<String>()
    @ConfigurationElement(key: "permitted_keys")
    private(set) var permittedKeys = Set<String>()
    @ConfigurationElement(key: "check_private_properties")
    private(set) var checkPrivateProperties = false

    func validate() throws(Issue) {
        guard restrictedKeys.union(permittedKeys).allSatisfy(Self.isQualifiedKey)
        else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }

    private static func isQualifiedKey(_ entry: String) -> Bool {
        let parts = entry.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].isEmpty,
              !entry.contains(where: \.isWhitespace) else { return false }
        let type = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        return type.count >= 2 && type.allSatisfy { !$0.isEmpty }
    }
}
