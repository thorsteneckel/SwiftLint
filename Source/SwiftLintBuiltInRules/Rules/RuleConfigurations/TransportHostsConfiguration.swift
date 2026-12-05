import Foundation
import SwiftLintCore

/// Hosts on which this client must provide the project's required transport protection.
@AutoConfigParser
struct TransportHostsConfiguration<Parent: Rule>: SeverityBasedRuleConfiguration {
    @ConfigurationElement(key: "severity")
    private(set) var severityConfiguration = SeverityConfiguration<Parent>(.warning)
    @ConfigurationElement(key: "required_protection_hosts")
    private(set) var requiredProtectionHosts = Set<String>()
    @ConfigurationElement(key: "external_tunnel_hosts")
    private(set) var externalTunnelHosts = Set<String>()
    @ConfigurationElement(key: "test_hosts")
    private(set) var testHosts = Set<String>()

    @ConfigurationElement(key: "plaintext_client_inputs")
    private(set) var plaintextClientInputs = Set<String>()

    func validate() throws(Issue) {
        let all = requiredProtectionHosts.union(externalTunnelHosts).union(testHosts)
        guard all.allSatisfy({ CurlClientTransfer.hostName($0) != nil }),
              plaintextClientInputs.allSatisfy({ ConfiguredCallInput($0) != nil })
        else { throw Issue.invalidConfiguration(ruleID: Parent.identifier) }
    }

    var checkedHosts: Set<String> {
        Set(requiredProtectionHosts.compactMap(CurlClientTransfer.hostName))
            .subtracting(externalTunnelHosts.compactMap(CurlClientTransfer.hostName))
            .subtracting(testHosts.compactMap(CurlClientTransfer.hostName))
    }
}
