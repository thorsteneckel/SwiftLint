import SwiftLintCore

struct LegacySNMPVersionRule: AnalyzerRule {
    var configuration = NetSNMPModuleConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "legacy_snmp_version",
        name: "Legacy SNMP Version",
        description: "Use the required modern SNMP version in configured macOS client modules",
        rationale: """
            List production clients requiring SNMPv3 under `client_modules`. A macOS Net-SNMP session
            explicitly set to the supported legacy v1 or v2c protocol is reported at its opening call.
            Keep a documented exception for an isolated legacy monitoring zone in its own configuration.

            The analyzer follows the last known version on a freshly initialized local session and verifies
            the opening function, property and version macro in the selected system SDK headers. Inspect
            runtime-configured versions separately. SNMPv3 confidentiality is a separate policy.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let sessions = MacOSNetSNMPSession.openings(
            in: file, arguments: compilerArguments, modules: configuration.clientModules, ruleID: Self.identifier
        )
        return sessions.compactMap { session in
            guard let version = session.version, ["SNMP_VERSION_1", "SNMP_VERSION_2c"].contains(version)
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: session.opening))
        }
    }
}
