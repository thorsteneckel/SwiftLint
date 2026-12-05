import SwiftLintCore
import SwiftSyntax

struct TelnetTransportPolicyRule: AnalyzerRule {
    var configuration = TransportHostsConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "telnet_transport_policy",
        name: "Telnet Transport Policy",
        description: "Use the required protected transport for Telnet connections to registered hosts",
        rationale: """
            Register exact host names in required_protection_hosts where the project requires protected
            Telnet. The check resolves a Foundation.Process launch of the system curl client with a literal
            telnet URL, disabled startup configuration and a direct connection. A port, a TCP connection or
            an imported networking module does not identify a Telnet transfer. Document independently
            verified tunnels in external_tunnel_hosts and local fixtures in test_hosts. Loopback is excluded.
            Register a package or project connection method in plaintext_client_inputs only if its documented
            contract fixes Telnet without transport protection. Specify the one-based hostname argument, a
            vertical bar and the exact declaration USR. Generic TCP and state-dependent methods do not qualify.

            For a protected endpoint named `remote.invalid`, this `.swiftlint.yml` also registers the second
            argument of `catalog(_:host:)` in module `main`. Register such an adapter only after confirming
            that its implementation uses plaintext Telnet. Substitute its SourceKit USR (`key.usr`).

            ```yaml
            analyzer_rules:
              - telnet_transport_policy
            telnet_transport_policy:
              required_protection_hosts:
                - 'remote.invalid'
              plaintext_client_inputs:
                - '2|s:4main7catalog_4hostySi_SStF'
            ```
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let tcpPort = 23",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            @available(*, unavailable)
            func fixture() throws {
                let tool = URL(fileURLWithPath: "/usr/bin/curl")
                let inputs = ["-q", "--noproxy", "*", "telnet://sample.example.invalid"]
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
        var matches = launches.compactMap { launch -> FunctionCallExprSyntax? in
            guard let transfer = CurlClientTransfer(launch: launch, calls: calls, clientOptions: []),
                  transfer.scheme == "telnet", hosts.contains(transfer.host) else { return nil }
            return launch.run
        }
        if !configuration.plaintextClientInputs.isEmpty {
            let visitor = RegisteredCleartextClientHosts(hosts: hosts, inputs: configuration.plaintextClientInputs,
                                                         calls: calls)
            visitor.walk(file.syntaxTree)
            matches += visitor.matches
        }
        return matches.map { call in
            let location = Location(file: file, position: call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}
