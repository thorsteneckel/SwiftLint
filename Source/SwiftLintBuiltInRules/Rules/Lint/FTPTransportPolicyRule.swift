import SwiftLintCore
import SwiftSyntax

struct FTPTransportPolicyRule: AnalyzerRule {
    var configuration = TransportHostsConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "ftp_transport_policy",
        name: "FTP Transport Policy",
        description: "Require protected FTP control and data channels for registered hosts",
        rationale: """
            Apply the target's transport policy to identified FTP clients on required_protection_hosts. On a
            direct system curl launch, explicit FTPS on an ftp URL can require TLS on both channels. A
            control-only setting leaves data unprotected, opportunistic TLS permits fallback, and CCC asks
            to clear the authenticated control channel. An ftps URL by itself selects implicit TLS.
            The analyzer checks explicit downgrade options separately. SFTP is a different protocol.
            Register reviewed external tunnels covering both channels in external_tunnel_hosts and local
            fixtures in test_hosts. For a known package or project API whose contract always uses unprotected
            FTP, register the one-based hostname argument and method USR in plaintext_client_inputs.

            For a protected endpoint named `remote.invalid`, this `.swiftlint.yml` also registers the second
            argument of `catalog(_:host:)` in module `main`. Register such an adapter only after confirming
            that its implementation always uses unprotected FTP. Substitute its SourceKit USR (`key.usr`).

            ```yaml
            analyzer_rules:
              - ftp_transport_policy
            ftp_transport_policy:
              required_protection_hosts:
                - 'remote.invalid'
              plaintext_client_inputs:
                - '2|s:4main7catalog_4hostySi_SStF'
            ```
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let ftpPort = 21",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            @available(*, unavailable)
            func fixture() throws {
                let tool = URL(fileURLWithPath: "/usr/bin/curl")
                let inputs = ["-q", "--noproxy", "*", "ftp://sample.example.invalid"]
                _ = try ↓Process.run(tool, arguments: inputs)
            }
            """.asExample(configuration: ["required_protection_hosts": ["sample.example.invalid"]],
                          testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let hosts = configuration.checkedHosts
        guard !hosts.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let calls = FoundationProcessCalls(file: file, arguments: compilerArguments) else { return [] }
        let launches = AppleCompilerTarget.matches(compilerArguments) ? calls.launches : []
        var findings = launches.compactMap { launch -> StyleViolation? in
            guard let transfer = CurlClientTransfer(launch: launch, calls: calls, clientOptions: Self.options),
                  hosts.contains(transfer.host), let reason = Self.reason(for: transfer) else { return nil }
            let location = Location(file: file, position: launch.run.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
        if !configuration.plaintextClientInputs.isEmpty {
            let visitor = RegisteredCleartextClientHosts(hosts: hosts, inputs: configuration.plaintextClientInputs,
                                                         calls: calls)
            visitor.walk(file.syntaxTree)
            findings += visitor.matches.map { call in
                let location = Location(file: file, position: call.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
        return findings
    }

    static let options: Set<String> = [
        "--ssl",
        "--ftp-ssl",
        "--ssl-reqd",
        "--ftp-ssl-reqd",
        "--ftp-ssl-control",
        "--ftp-ssl-ccc",
        "--ftp-pasv",
        "--list-only",
        "-l",
    ]

    static func reason(for transfer: CurlClientTransfer) -> String? {
        guard transfer.scheme == "ftp" || transfer.scheme == "ftps" else { return nil }
        if transfer.options.contains("--ftp-ssl-ccc") {
            return "The FTP client requests a clear control channel after authentication"
        }
        let mandatory = !transfer.options.isDisjoint(with: ["--ssl-reqd", "--ftp-ssl-reqd"])
        let optional = !transfer.options.isDisjoint(with: ["--ssl", "--ftp-ssl"])
        if mandatory {
            return nil
        }
        if transfer.options.contains("--ftp-ssl-control") {
            // Different curl versions prioritize simultaneous optional and control-only settings differently.
            guard !optional else { return nil }
            return "The FTP client protects login but permits a clear data channel"
        }
        if transfer.scheme == "ftps" {
            return nil
        }
        if optional {
            return "The FTP client allows a fallback when TLS is unavailable"
        }
        return "Require TLS for both FTP control and data channels on this host"
    }
}
