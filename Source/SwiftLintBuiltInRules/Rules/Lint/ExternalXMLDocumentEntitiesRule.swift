import Foundation
import SwiftLintCore
import SwiftSyntax

struct ExternalXMLDocumentEntitiesRule: AnalyzerRule {
    var configuration = XMLInputConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "external_xml_document_entities",
        name: "External XML Document Entities",
        description: "Review unconditional external entity loading in an XMLDocument created from external input",
        rationale: """
            Foundation's nodeLoadExternalEntitiesAlways option permits loading external entities when
            processing an XML document. The analyzer recognizes literal HTTP or HTTPS document URLs and
            configured XML input parameters or input-producing functions. List their resolved declaration
            paths under `untrusted_inputs`, for example App.decode(_:).payload or App.fetchXML().

            Select a policy appropriate to the document source. On modern macOS an empty option set can
            still load entities that do not require network access. The explicitly unconditional policy
            has different behavior from the default, same-origin and never policies. Trusted validation
            tools can use local resources under a separate contract. The same-origin option requires a document URI.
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
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.calls.compactMap { call in
            guard let input = call.arguments.first, let label = input.label, let options = call.arguments.last,
                  XMLInputOrigins.isFoundation(label, named: ["XMLDocument", "init(\(label.text):options:)"],
                                               path: path, arguments: compilerArguments),
                  visitor.origins.isExternal(input.expression, networkURL: label.text == "contentsOf",
                                             configured: configuration.untrustedInputs, path: path,
                                             arguments: compilerArguments),
                  Self.loadsAll(options.expression, origins: visitor.origins, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: options.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static func loadsAll(
        _ expression: ExprSyntax, origins: XMLInputOrigins, path: URL, arguments: [String]
    ) -> Bool {
        var seen = Set<Int>()
        guard let value = origins.constants.value(of: expression, in: path, arguments: arguments, visited: &seen)
        else { return false }
        let flags = value.as(ArrayExprSyntax.self)?.elements.map(\.expression) ?? [value]
        var always = false
        for flag in flags {
            guard let name = flag.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  XMLInputOrigins.isFoundation(name, named: ["XMLNode", "Options", name.text],
                                               path: path, arguments: arguments)
            else { return false }
            switch name.text {
            case "nodeLoadExternalEntitiesAlways": always = true
            case "nodeLoadExternalEntitiesSameOriginOnly", "nodeLoadExternalEntitiesNever": return false
            default: continue
            }
        }
        return always
    }

    private final class Visitor: SyntaxVisitor {
        var origins = XMLInputOrigins()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { origins.constants.record(node) }

        override func visitPost(_ node: FunctionParameterSyntax) { origins.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard node.arguments.count == 2, let first = node.arguments.first?.label?.text,
                  ["data", "xmlString", "contentsOf"].contains(first), node.arguments.last?.label?.text == "options"
            else { return }
            calls.append(node)
        }
    }
}
