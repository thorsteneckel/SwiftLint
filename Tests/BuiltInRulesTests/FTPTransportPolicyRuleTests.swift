import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct FTPTransportPolicyRuleTests {
    @Test(arguments: [
        ("ftp", "", true),
        ("ftp", "--ssl", true),
        ("ftp", "--ssl-reqd", false),
        ("ftp", "--ftp-ssl-control", true),
        ("ftps", "", false),
        ("ftps", "--ftp-ssl-control", true),
        ("ftps", "--ftp-ssl-ccc", true),
        ("sftp", "--ftp-ssl-control", false),
        ("https", "", false),
    ])
    func distinguishesControlAndDataProtection(_ scheme: String, option: String, violation: Bool) throws {
        let flags = option.isEmpty ? [] : [option]
        let argv = ["-q"] + flags + [scheme + "://inventory.invalid"]
        let transfer = try #require(CurlClientTransfer(
            arguments: argv, emptyEnvironment: true, clientOptions: FTPTransportPolicyRule.options
        ))
        #expect((FTPTransportPolicyRule.reason(for: transfer) != nil) == violation)
    }

    @Test
    func resolvesDocumentedPlaintextClientWithoutMatchingAnOverload() throws {
        let config = try #require(makeConfig([
            "required_protection_hosts": ["remote.invalid"],
            "plaintext_client_inputs": ["2|s:4main7catalog_4hostySi_SStF"],
        ], "ftp_transport_policy"))
        let source = #"""
            func catalog(_ index: Int, host: String) {}
            func catalog(_ index: String, host: Int) {}
            func fixture() {
                let remote = "remote.invalid"
                catalog(1, host: remote)
                catalog(remote, host: 1)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true)
            .compactMap(\.location.line) == [5])
    }

    #if os(macOS)
    @Test
    func checksRealProcessLaunchModesAndExplicitExceptions() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "required_protection_hosts": ["remote.invalid", "tunnel.invalid"],
            "external_tunnel_hosts": ["tunnel.invalid"],
        ], "ftp_transport_policy"))
        let source = #"""
            import Foundation
            @available(*, unavailable)
            func fixture() throws {
                let curl = URL(fileURLWithPath: "/usr/bin/curl")
                let plain = "ftp://remote.invalid/file"
                let implicit = "ftps://remote.invalid/file"
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", plain])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "--ssl-reqd", plain])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "--ftp-ssl-control", implicit])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "--ftp-ssl-ccc", implicit])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "--ssl", plain])
                _ = try Process.run(curl, arguments: ["-q", "--noproxy", "*", "ftp://tunnel.invalid"])
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [7, 9, 10, 11])
        #expect(findings.allSatisfy { $0.severity == .error })
    }
    #endif
}
