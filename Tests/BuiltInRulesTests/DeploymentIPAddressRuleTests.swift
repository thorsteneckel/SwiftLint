import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DeploymentIPAddressRuleTests {
    @Test
    func normalizesAddressForms() {
        #expect(NumericIPAddress("2001:0db8:0:0:0:0:0:1") == NumericIPAddress("2001:db8::1"))
        #expect(NumericIPAddress("::ffff:127.1.2.3")?.isLoopback == true)
        #expect(NumericIPAddress("0:0:0:0::")?.isUnspecified == true)
        #expect(NumericIPAddress("192.0.2.256") == nil)
        #expect(NumericIPAddress("2001:db8::a::1") == nil)
    }

    #if canImport(Network)
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyClientEndpoints() throws {
        let path = URL.cwd.appending(path: "Client.swift")
        let code = """
            import Network
            let ipv6: NWEndpoint.Host = "2001:db8::1"
            let client = NWConnection(host: ipv6, port: 443, using: .tcp)
            let other = NWConnection(to: .hostPort(host: "192.0.2.17", port: 443), using: .tcp)
            let local = NWConnection(host: "127.0.3.1", port: 80, using: .tcp)
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let rule = try DeploymentIPAddressRule(configuration: ["allowed_addresses": ["2001:0db8:0:0:0:0:0:1"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4])
    }
    #endif
}
