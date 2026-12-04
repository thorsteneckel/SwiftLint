import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct LegacySNMPVersionRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit && NetSNMPFixture.isAvailable))
    func checksSupportedLegacyVersionsAtTheClientBoundary() throws {
        let source = """
            import SystemSNMP
            func monitor() {
                var session = netsnmp_session()
                snmp_sess_init(&session)
                session.version = Int(SNMP_VERSION_1)
                _ = snmp_open(&session)
            }
            """
        let rule = try LegacySNMPVersionRule(configuration: ["client_modules": ["Monitoring"]])
        let (file, arguments) = try NetSNMPFixture.make(source)
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [6])
        #expect(LegacySNMPVersionRule().validate(file: file, compilerArguments: arguments).isEmpty)
        let second = source.replacingOccurrences(of: "SNMP_VERSION_1", with: "SNMP_VERSION_2c")
        let (legacy, secondArguments) = try NetSNMPFixture.make(second)
        #expect(rule.validate(file: legacy, compilerArguments: secondArguments).count == 1)
        let modern = source.replacingOccurrences(of: "SNMP_VERSION_1", with: "SNMP_VERSION_3")
        let (secure, inputs) = try NetSNMPFixture.make(modern)
        #expect(rule.validate(file: secure, compilerArguments: inputs).isEmpty)
    }
}
#endif
