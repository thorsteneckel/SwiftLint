import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import SwiftLintCore

struct StaleStreamResultDocumentationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "stale_stream_result_documentation",
        name: "Stale Stream Result Documentation",
        description: "Keep a documented stream result consistent with the public function's actual result type",
        rationale: """
            A summary that explicitly promises to return a stream of elements, or a Returns field that makes
            the same promise, conflicts with a standard numeric, Boolean or Void result. The analyzer reads
            these two fields from the compiler's rendered documentation and recognizes explicit English and
            German descriptions. Examples, parameter documentation, callbacks and discussions may describe
            other streams. Return types with unknown sequence semantics are outside this check.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            /// Returns the number of items.
            public func count() -> Int { 4 }
            """,
        ]),
        triggeringExamples: #examples([
            """
            /// Returns a stream of positions.
            public func ↓count() -> Int { 4 }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let functions = PublicFunctionDocumentation.collect(
            in: file, arguments: compilerArguments, configuration: configuration,
            returnNames: Set(Self.scalarIDs.keys), requiringDocumentation: true
        )
        return functions.compactMap { function in
            guard !function.lines.isEmpty, let result = function.result.onlyElement, let xml = function.renderedXML,
                  Self.isScalar(result),
                  StreamResultProse.claimsStream(in: xml) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: function.position))
        }
    }

    private static func isScalar(_ result: PublicFunctionDocumentation.Fragment) -> Bool {
        guard let id = result.preciseIdentifier else { return result.spelling == "()" }
        return scalarIDs[result.spelling] == id
    }

    private static let scalarIDs = [
        "Void": "s:s4Voida",
        "Bool": "s:Sb",
        "Int": "s:Si",
        "UInt": "s:Su",
        "Float": "s:Sf",
        "Double": "s:Sd",
        "Int8": "s:s4Int8V",
        "Int16": "s:s5Int16V",
        "Int32": "s:s5Int32V",
        "Int64": "s:s5Int64V",
        "UInt8": "s:s5UInt8V",
        "UInt16": "s:s6UInt16V",
        "UInt32": "s:s6UInt32V",
        "UInt64": "s:s6UInt64V",
    ]
}

private final class StreamResultProse: NSObject, XMLParserDelegate {
    private var path = [String]()
    private var text = ""
    private var simpleParagraph = false
    private var found = false

    static func claimsStream(in xml: String) -> Bool {
        let visitor = StreamResultProse()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = visitor
        return parser.parse() && visitor.found
    }

    func parser(
        _: XMLParser,
        didStartElement name: String,
        namespaceURI _: String?,
        qualifiedName _: String?,
        attributes _: [String: String]
    ) {
        path.append(name)
        if path.count == 4, path[1] == "CommentParts", name == "Para",
           ["Abstract", "ResultDiscussion"].contains(path[2]) {
            simpleParagraph = true
            text = ""
        } else {
            simpleParagraph = false
        }
    }

    func parser(_: XMLParser, foundCharacters characters: String) {
        if simpleParagraph {
            text += characters
        }
    }

    func parser(_: XMLParser, didEndElement name: String, namespaceURI _: String?, qualifiedName _: String?) {
        if simpleParagraph, name == "Para" {
            let sentence = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let result = path[2] == "ResultDiscussion"
            let promises = [
                "returns a stream of ",
                "returns an async stream of ",
                "returns an asynchronous stream of ",
                "liefert einen stream von ",
                "liefert eine folge von ",
            ]
            let nouns = [
                "a stream of ",
                "an async stream of ",
                "an asynchronous stream of ",
                "ein stream von ",
                "eine folge von ",
            ]
            found = found || promises.contains(where: sentence.hasPrefix) ||
                (result && nouns.contains(where: sentence.hasPrefix))
        }
        simpleParagraph = false
        path.removeLast()
    }
}
