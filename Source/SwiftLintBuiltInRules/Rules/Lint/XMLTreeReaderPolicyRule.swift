import SwiftLintCore
import SwiftSyntax

struct XMLTreeReaderPolicyRule: AnalyzerRule {
    var configuration = XMLTreeReaderPolicyConfiguration()

    static let description = RuleDescription(
        identifier: "xml_tree_reader_policy",
        name: "XML Tree Reader Policy",
        description: "Review unrestricted entity resolution when constructing a tree from external XML events",
        rationale: """
            A tree built from XMLParser events inherits the reader's input and resolution policy.
            The analyzer follows the reader to parse() and verifies an active, strongly held, file-local final
            delegate. It must attach an element constructed from the event's name to a stored XML tree, or pass
            that name to a tree writer listed in tree_writer_usrs. An unrestricted reader admits external
            resources while building the tree. External parameters and factories are configured by resolved
            declaration paths under untrusted_inputs. Delegates that implement their own resolver or change the
            reader require separate review. XMLDocument inputs have their own load options.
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
        guard !visitor.parses.isEmpty else { return [] }
        let definitions = XMLDelegateDefinitions(viewMode: .sourceAccurate)
        definitions.walk(tree)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let inputs = configuration.untrustedInputs
        return visitor.parses.compactMap { call in
            guard let trace = XMLParserTrace(call: call, origins: visitor.origins, inputs: inputs,
                                             path: path, arguments: compilerArguments),
                  trace.resolvesEntities, trace.policy == "always", trace.unset("allowedExternalEntityURLs"),
                  let methods = definitions.methods(for: trace, types: types),
                  XMLEventTreeBuilder(trace: trace, treeWriters: configuration.treeWriterUSRs).buildsTree(methods)
            else { return nil }
            let location = Location(file: file, position: trace.parseName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}
