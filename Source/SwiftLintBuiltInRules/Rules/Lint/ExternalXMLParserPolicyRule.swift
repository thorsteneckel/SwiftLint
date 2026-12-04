import Foundation
import SwiftLintCore
import SwiftSyntax

struct ExternalXMLParserPolicyRule: AnalyzerRule {
    var configuration = XMLInputConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "external_xml_parser_policy",
        name: "External XML Parser Policy",
        description: "Review unrestricted external entity resolution when parsing external XML",
        rationale: """
            An XMLParser can report external entities and permit their resolution from any origin. The
            analyzer checks both settings on the same local parser when parse() is called. It recognizes
            literal HTTP(S) input URLs and input parameters or factories listed under `untrusted_inputs`
            by their resolved declaration paths, for example App.decode(_:).payload or App.fetchXML().

            Select the external entity policy required by the input contract. Parsers passed to another
            component, assigned a custom delegate or configured with an explicit URL set require a
            separate review. Input size and limits on internal entity expansion are separate concerns.
            """,
        kind: .lint,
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
                  trace.resolvesEntities, trace.policy == "always",
                  trace.unset("delegate"), trace.unset("allowedExternalEntityURLs") else { return nil }
            let location = Location(file: file, position: trace.parseName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}
