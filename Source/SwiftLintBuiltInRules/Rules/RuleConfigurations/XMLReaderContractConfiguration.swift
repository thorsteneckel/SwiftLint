import Foundation
import SwiftLintCore

@AutoConfigParser
struct XMLReaderContractConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "untrusted_inputs")
    private(set) var untrustedInputs = Set<String>()
    @ConfigurationElement(key: "reader_inputs")
    private(set) var readerInputs = Set<String>()
    @ConfigurationElement(key: "restricted_reader_usrs")
    private(set) var restrictedReaderUSRs = Set<String>()
    @ConfigurationElement(key: "unrestricted_reader_usrs")
    private(set) var unrestrictedReaderUSRs = Set<String>()

    struct ReaderInput {
        let usr: String
        let position: Int

        init?(_ text: String) {
            let parts = text.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, parts[0].utf8.allSatisfy({ (48...57).contains($0) }),
                  let position = Int(parts[0]), position > 0 else { return nil }
            let usr = String(parts[1])
            guard XMLReaderContractConfiguration.valid(usr) else { return nil }
            self.usr = usr
            self.position = position
        }
    }

    func validate() throws(Issue) {
        let inputs = readerInputs.compactMap(ReaderInput.init)
        let registered = Set(inputs.map(\.usr))
        guard inputs.count == readerInputs.count, restrictedReaderUSRs.isDisjoint(with: unrestrictedReaderUSRs),
              restrictedReaderUSRs.union(unrestrictedReaderUSRs).isSubset(of: registered)
        else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }

    private static func valid(_ usr: String) -> Bool {
        (usr.hasPrefix("s:") || usr.hasPrefix("c:")) && usr.count > 2 && !usr.contains(where: \.isWhitespace)
    }
}
