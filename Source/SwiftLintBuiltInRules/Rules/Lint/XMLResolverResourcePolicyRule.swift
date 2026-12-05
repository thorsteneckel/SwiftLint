import Foundation
import SwiftLintCore
import SwiftSyntax

struct XMLResolverResourcePolicyRule: AnalyzerRule {
    var configuration = XMLResolverResourcePolicyConfiguration()

    static let description = RuleDescription(
        identifier: "xml_resolver_resource_policy",
        name: "XML Resolver Resource Policy",
        description: "Restrict the resources selected by resolvers for external XML input",
        rationale: """
            Configure permitted_entity_urls with the exact resource URLs approved by the consumer. On a
            parser handling external input, compare its explicit URL selection with these resources.
            A custom delegate is reviewed only when its actual Foundation resolver method directly forwards
            the entity name or system identifier to a function listed in unrestricted_resolver_usrs.
            A delegate that maps names to local catalog entries can implement a closed resource policy.
            Identify external parameters and factories under untrusted_inputs by resolved declaration path.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func local() -> Bool { XMLParser(data: Data("<fixture/>".utf8)).parse() }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func read(_ source: Data) -> Bool {
                let reader = XMLParser(data: source)
                reader.shouldResolveExternalEntities = true
                reader.externalEntityResolvingPolicy = .noNetwork
                reader.allowedExternalEntityURLs = [URL(fileURLWithPath: "/Catalog/additional.dtd")]
                return reader.↓parse()
            }
            """.asExample(configuration: ["untrusted_inputs": ["main.read(_:).source"]],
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
        guard !visitor.parses.isEmpty else { return [] }
        let definitions = XMLDelegateDefinitions(viewMode: .sourceAccurate)
        definitions.walk(tree)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let urls = Set(configuration.permittedEntityURLs.compactMap(XMLResolverResourcePolicyConfiguration.resource))
        let inputs = configuration.untrustedInputs
        return visitor.parses.compactMap { call in
            guard let trace = XMLParserTrace(call: call, origins: visitor.origins, inputs: inputs,
                                             path: path, arguments: compilerArguments) else { return nil }
            let resolvers = configuration.unrestrictedResolverUSRs
            let resources = XMLResolverResources(trace: trace, types: types, definitions: definitions,
                                                 permitted: urls, unrestrictedResolvers: resolvers)
            guard let reason = resources.finding() else { return nil }
            let location = Location(file: file, position: trace.parseName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}
