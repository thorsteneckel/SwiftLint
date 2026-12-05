@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ObsoleteTLSMinimumRuleTests {
    #if canImport(Security) && canImport(Darwin)
    @Test
    func distinguishesMinimumsMaximumsAndProjectAPIs() throws {
        let config = try #require(makeConfig(nil, ObsoleteTLSMinimumRule.identifier))
        let example = Example(code: """
            import Foundation
            import Security
            struct Local { var tlsMinimumSupportedProtocolVersion: tls_protocol_version_t = .TLSv13 }
            func set(_ session: URLSessionConfiguration, _ options: sec_protocol_options_t, _ local: inout Local) {
                session.tlsMinimumSupportedProtocolVersion = .TLSv10
                session.tlsMaximumSupportedProtocolVersion = .TLSv11
                sec_protocol_options_set_min_tls_protocol_version(options, .TLSv11)
                session.tlsMinimumSupportedProtocolVersion = .TLSv12
                local.tlsMinimumSupportedProtocolVersion = .TLSv10
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5, 7])
    }

    @Test
    func checksDefaultsForwardedBySimpleWrappers() throws {
        let config = try #require(makeConfig(["require_tls_1_3": true], ObsoleteTLSMinimumRule.identifier))
        let example = Example(code: """
            import Security
            func minimum(_ options: sec_protocol_options_t, version level: tls_protocol_version_t = .TLSv12) {
                sec_protocol_options_set_min_tls_protocol_version(options, level)
            }
            func maximum(_ options: sec_protocol_options_t, version: tls_protocol_version_t = .TLSv10) {
                sec_protocol_options_set_max_tls_protocol_version(options, version)
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2])
        #expect(findings.first?.reason.contains("1.3") == true)
    }

    @Test
    func resolvesImmutableFloorsAndStraightLineDefaults() throws {
        let config = try #require(makeConfig(nil, ObsoleteTLSMinimumRule.identifier))
        let example = Example(code: """
            import Foundation
            import Security
            func configure(_ session: URLSessionConfiguration, level: tls_protocol_version_t = .TLSv10) {
                session.waitsForConnectivity = true
                let alias = level
                session.tlsMinimumSupportedProtocolVersion = alias
            }
            func constant(_ session: URLSessionConfiguration) {
                let floor: tls_protocol_version_t = .TLSv11
                let alias = floor
                session.tlsMaximumSupportedProtocolVersion = alias
                session.tlsMinimumSupportedProtocolVersion = alias
            }
            func conditional(_ session: URLSessionConfiguration, level: tls_protocol_version_t = .TLSv10) {
                guard level == .TLSv13 else { return }
                session.tlsMinimumSupportedProtocolVersion = level
            }
            func dynamic(_ session: URLSessionConfiguration, level: tls_protocol_version_t = .TLSv10) {
                var copy = level
                copy = .TLSv13
                session.tlsMinimumSupportedProtocolVersion = copy
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 12])
    }
    #endif
}
