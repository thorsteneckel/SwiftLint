import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SNMPSessionPrivacyRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit && NetSNMPFixture.isAvailable))
    func checksTheFinalExplicitLevelOnTheOpenedV3Session() throws {
        let source = """
            import SystemSNMP
            func monitor() {
                var session = netsnmp_session()
                snmp_sess_init(&session)
                session.version = Int(SNMP_VERSION_3)
                session.securityLevel = SNMP_SEC_LEVEL_AUTHNOPRIV
                _ = snmp_open(&session)
            }
            """
        let rule = try SNMPSessionPrivacyRule(configuration: ["client_modules": ["Monitoring"]])
        let (file, arguments) = try NetSNMPFixture.make(source)
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [7])
        #expect(SNMPSessionPrivacyRule().validate(file: file, compilerArguments: arguments).isEmpty)
        let upgraded = source.replacingOccurrences(of: "_ = snmp_open", with: """
            session.securityLevel = SNMP_SEC_LEVEL_AUTHPRIV
                _ = snmp_open
            """)
        let (secure, inputs) = try NetSNMPFixture.make(upgraded)
        #expect(rule.validate(file: secure, compilerArguments: inputs).isEmpty)
    }
}
#endif
