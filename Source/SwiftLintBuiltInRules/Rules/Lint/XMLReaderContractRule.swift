import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct XMLReaderContractRule: AnalyzerRule {
    var configuration = XMLReaderContractConfiguration()

    static let description = RuleDescription(
        identifier: "xml_reader_contract",
        name: "XML Reader Contract",
        description: "Review the external-resource contract of a registered XML reader when it receives external input",
        rationale: """
            Register each package or project reader input as a one-based argument position, a vertical bar,
            and the declaration USR in reader_inputs (for example 1|s:...). Identify external parameters and
            factories by declaration path in untrusted_inputs. Record a fixed restricted resource contract
            in restricted_reader_usrs or a known unrestricted contract in unrestricted_reader_usrs. An
            unclassified reader on external input requests review of the particular call and package version.
            Leave state-dependent APIs unclassified unless every accepted option obeys the documented contract.
            Native Foundation readers have separate option and resolver checks. Local XML literals and imports
            alone do not describe an external input flow.

            This `.swiftlint.yml` checks the first argument of `xmlRead(_:flags:)` in module `main` when it
            receives `decode(_:)`'s source parameter. For a different module or overload, substitute the
            reader's SourceKit USR (`key.usr`) and its caller's qualified parameter path.

            ```yaml
            analyzer_rules:
              - xml_reader_contract
            xml_reader_contract:
              reader_inputs:
                - '1|s:4main7xmlRead_5flagsySS_SitF'
              untrusted_inputs:
                - 'main.decode(_:).source'
            ```
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func readXML(_ text: String) {}\nfunc decode() { readXML(\"<fixture/>\") }",
        ]),
        triggeringExamples: #examples([
            """
            func xmlRead(_ text: String, flags: Int) {}
            func decode(_ source: String) { ↓xmlRead(source, flags: 0) }
            """.asExample(configuration: [
                "reader_inputs": ["1|s:4main7xmlRead_5flagsySS_SitF"],
                "untrusted_inputs": ["main.decode(_:).source"],
            ]),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let entries = configuration.readerInputs.compactMap(XMLReaderContractConfiguration.ReaderInput.init)
            .filter { !configuration.restrictedReaderUSRs.contains($0.usr) }
        guard !entries.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let positions = Dictionary(grouping: entries, by: \.usr).mapValues { $0.map(\.position) }
        let candidates = Set(entries.map(\.position))
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.calls.compactMap { call in
            guard call.arguments.enumerated().contains(where: { offset, item in
                candidates.contains(offset + 1) && (item.expression.is(DeclReferenceExprSyntax.self) ||
                    item.expression.is(ForceUnwrapExprSyntax.self) || item.expression.is(FunctionCallExprSyntax.self))
            }), let token = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let usr = Self.reader(token, path: path, arguments: compilerArguments),
                  let indices = positions[usr], indices.contains(where: { position in
                      guard let index = call.arguments.index(call.arguments.startIndex, offsetBy: position - 1,
                                                             limitedBy: call.arguments.endIndex),
                            index != call.arguments.endIndex else { return false }
                      return visitor.origins.isExternal(call.arguments[index].expression, networkURL: true,
                                                        configured: configuration.untrustedInputs, path: path,
                                                        arguments: compilerArguments)
                  }) else { return nil }
            let name = token.text
            let reason = configuration.unrestrictedReaderUSRs.contains(usr)
                ? "The registered reader " + name + " permits unrestricted external resources for this input"
                : "Review the installed XML reader " + name + " and document its external-resource policy"
            let location = Location(file: file, position: call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private static func reader(_ token: TokenSyntax, path: URL, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let module = info["key.modulename"] as? String,
              let root = module.split(separator: ".").first,
              !["Foundation", "FoundationEssentials", "FoundationXML"].contains(String(root))
        else { return nil }
        if let candidates = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] {
            let constructors = candidates.filter {
                $0["key.kind"]?.isEqualTo("source.lang.swift.ref.function.constructor") == true
            }
            if !constructors.isEmpty {
                return constructors.onlyElement?["key.usr"] as? String
            }
        }
        guard let kind = info["key.kind"] as? String, kind.hasPrefix("source.lang.swift.ref.function.")
        else { return nil }
        return info["key.usr"] as? String
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()
        var origins = XMLInputOrigins()

        override func visitPost(_ node: VariableDeclSyntax) { origins.constants.record(node) }

        override func visitPost(_ node: FunctionParameterSyntax) { origins.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if !node.arguments.isEmpty {
                calls.append(node)
            }
        }
    }
}
