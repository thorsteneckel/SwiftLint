import SwiftLintCore

@AutoConfigParser
struct ExcessiveFilePermissionsConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "file_forbidden_bits")
    private(set) var fileForbiddenBits = PermissionMask(bits: 0o002)
    @ConfigurationElement(key: "directory_forbidden_bits")
    private(set) var directoryForbiddenBits = PermissionMask(bits: 0o002)
    @ConfigurationElement(key: "existing_item_forbidden_bits")
    private(set) var existingItemForbiddenBits = PermissionMask(bits: 0o002)
}

struct PermissionMask: AcceptableByConfigurationElement, Equatable, Sendable {
    let bits: Int

    init(bits: Int) {
        self.bits = bits
    }

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let text = value as? String, text.hasPrefix("0o"),
              (1...4).contains(text.dropFirst(2).count),
              text.dropFirst(2).allSatisfy({ ("0"..."7").contains($0) }),
              let bits = Int(text.dropFirst(2), radix: 8) else {
            throw .invalidConfiguration(ruleID: ruleID, message: "Expected an octal permission mask such as \"0o002\"")
        }
        self.bits = bits
    }

    func asOption() -> OptionType {
        .string(Self.octal(bits))
    }

    static func octal(_ bits: Int) -> String {
        let digits = String(bits, radix: 8)
        return "0o" + String(repeating: "0", count: max(0, 3 - digits.count)) + digits
    }
}
