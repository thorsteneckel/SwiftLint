import SwiftLintCore

struct SNMPSessionPrivacyRule: AnalyzerRule {
    var configuration = NetSNMPModuleConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "snmp_session_privacy",
        name: "SNMP Session Privacy",
        description: "Use authenticated privacy when a configured macOS client opens an SNMPv3 session",
        rationale: """
            List clients whose traffic must remain confidential under `client_modules`. A v3 session with
            noAuthNoPriv or authNoPriv omits privacy. Keep expressly approved monitoring clients in their
            own module configuration. The analyzer follows explicit settings on a fresh local Net-SNMP
            session up to snmp_open or snmp_sess_open and verifies the symbols against the macOS SDK
            headers. Review runtime defaults and indirect configuration in the client's deployment.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let sessions = MacOSNetSNMPSession.openings(
            in: file, arguments: compilerArguments, modules: configuration.clientModules, ruleID: Self.identifier
        )
        return sessions.compactMap { session in
            guard session.version == "SNMP_VERSION_3", let level = session.securityLevel,
                  ["SNMP_SEC_LEVEL_NOAUTH", "SNMP_SEC_LEVEL_AUTHNOPRIV"].contains(level) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: session.opening))
        }
    }
}
