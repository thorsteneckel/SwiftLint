import Foundation
import SwiftLintCore

@AutoConfigParser
struct XMLResolverResourcePolicyConfiguration: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "untrusted_inputs")
    private(set) var untrustedInputs = Set<String>()
    @ConfigurationElement(key: "permitted_entity_urls")
    private(set) var permittedEntityURLs = Set<String>()
    @ConfigurationElement(key: "unrestricted_resolver_usrs")
    private(set) var unrestrictedResolverUSRs = Set<String>()

    func validate() throws(Issue) {
        guard permittedEntityURLs.allSatisfy({ Self.resource($0) != nil }),
              unrestrictedResolverUSRs.allSatisfy({
                  ($0.hasPrefix("s:") || $0.hasPrefix("c:")) && $0.count > 2 && !$0.contains(where: \.isWhitespace)
              }) else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }

    static func resource(_ text: String) -> URL? {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["file", "http", "https"].contains(scheme), url.baseURL == nil,
              !text.contains(where: \.isWhitespace),
              scheme == "file" ? url.path.hasPrefix("/") : url.host?.isEmpty == false else { return nil }
        return url
    }
}
