import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct TelnetTransportPolicyRuleTests {
    @Test
    func requiresASingleDocumentedDirectEndpoint() {
        let remote = "telnet://example.invalid"
        for args in [
            [remote],
            ["-q", remote],
            ["-q", "--proxy", "https://tunnel.invalid", remote],
            ["-q", "--noproxy", "*", "--version", remote],
            ["-q", "--noproxy", "*", remote, remote],
            ["-q", "--noproxy", "*", "telnet://127.0.0.1"],
            ["-q", "--noproxy", "*", "telnet://0x7f000001"],
            ["-q", "--noproxy", "*", "telnet://[::1]"],
            ["-q", "--noproxy", "*", "telnet://test.localhost"],
        ] {
            #expect(CurlClientTransfer(arguments: args, emptyEnvironment: false, clientOptions: []) == nil)
        }
        #expect(CurlClientTransfer(arguments: ["-q", remote], emptyEnvironment: true, clientOptions: [])?.host ==
            "example.invalid")
        #expect(CurlClientTransfer(arguments: ["-q", "--noproxy", "*", "telnet://127.office.invalid."],
                                   emptyEnvironment: false, clientOptions: [])?.host == "127.office.invalid")
    }

    @Test
    func resolvesTheRegisteredClientMethodAndHostnamePosition() throws {
        let config = try #require(makeConfig([
            "required_protection_hosts": ["remote.invalid"],
            "plaintext_client_inputs": ["2|s:4main7catalog_4hostySi_SStF"],
        ], "telnet_transport_policy"))
        let source = #"""
            func catalog(_ index: Int, host: String) {}
            func catalog(_ index: String, host: Int) {}
            func fixtures() {
                let name = "remote.invalid"
                catalog(1, host: name)
                catalog(name, host: 1)
                catalog(1, host: "localhost")
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5])
    }

    #if os(macOS)
    @Test
    func checksTheSystemClientAndHonorsHostSpecificExceptions() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "required_protection_hosts": ["REMOTE.invalid.", "tunnel.invalid", "lab.invalid"],
            "external_tunnel_hosts": ["tunnel.invalid"],
            "test_hosts": ["lab.invalid"],
        ], "telnet_transport_policy"))
        let source = #"""
            import Foundation
            @available(*, unavailable)
            func fixture() throws {
                let curl = URL(fileURLWithPath: "/usr/bin/curl")
                let other = URL(fileURLWithPath: "/usr/bin/true")
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "telnet://remote.invalid"])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "https://remote.invalid:23"])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "telnet://tunnel.invalid"])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "telnet://lab.invalid"])
                _ = try Process.run(other, arguments: ["-q", "--noproxy", "*", "telnet://remote.invalid"])
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [6])
        #expect(findings.allSatisfy { $0.severity == .error })
    }
    #endif
}
