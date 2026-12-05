import SwiftLintCore
import SwiftSyntax

struct RestrictedXMLEntityScopeRule: AnalyzerRule {
    var configuration = XMLInputConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "restricted_xml_entity_scope",
        name: "Restricted XML Entity Scope",
        description: "Select permitted resources when external XML can resolve local or same-origin entities",
        rationale: """
            Enable this policy in targets that require an enumerated set of resources for external XML input.
            Foundation's noNetwork policy can still resolve local resources. Same-origin resolution applies to
            parsers initialized with a document URL and allows resources from that origin. The analyzer follows
            a local XMLParser to parse(), checking its final switches, external input origin and URL selection.
            List input parameters or factories under untrusted_inputs by resolved declaration path.
            An explicit URL selection or custom delegate has its own contract. Input size and limits on internal
            expansion need separate controls.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func local() -> Bool { XMLParser(data: Data("<item/>".utf8)).parse() }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func decode(_ payload: Data) -> Bool {
                let reader = XMLParser(data: payload)
                reader.shouldResolveExternalEntities = true
                reader.externalEntityResolvingPolicy = .noNetwork
                return reader.↓parse()
            }
            """.asExample(configuration: ["untrusted_inputs": ["main.decode(_:).payload"]],
                          testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = XMLParserTraceVisitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let inputs = configuration.untrustedInputs
        return visitor.parses.compactMap { call in
            guard let trace = XMLParserTrace(call: call, origins: visitor.origins, inputs: inputs,
                                             path: path, arguments: compilerArguments),
                  trace.resolvesEntities, trace.unset("delegate"), trace.unset("allowedExternalEntityURLs"),
                  let policy = trace.policy,
                  policy == "noNetwork" || (policy == "sameOriginOnly" && trace.inputLabel == "contentsOf")
            else { return nil }
            let scope = policy == "noNetwork" ? "local" : "same-origin"
            let reason = "Select the permitted " + scope + " XML resources for this external input"
            let location = Location(file: file, position: trace.parseName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}
