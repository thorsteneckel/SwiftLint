import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ManualStringRawRepresentableRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "manual_string_raw_representable",
        name: "Manual String Raw Representable",
        description: "Use a String-backed enum when its handwritten raw-value conversions match exactly",
        rationale: """
            A String-backed enum synthesizes rawValue and a failable initializer. Keep the existing spelling
            of every raw value, including values that differ from their case names. Check that the two
            switches are inverses, each unknown value returns nil, and the synthesized declaration compiles.
            Public enums, serialization contracts, alternate spellings and custom matching require review.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "enum State: String { case ready = \"READY\", waiting = \"WAIT\" }",
        ]),
        triggeringExamples: #examples([
            """
            enum ↓State: RawRepresentable {
                case ready, waiting
                var rawValue: String { switch self { case .ready: "READY"; case .waiting: "WAIT" } }
                init?(rawValue: String) {
                    switch rawValue { case "READY": self = .ready; case "WAIT": self = .waiting; default: return nil }
                }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let mappings = tree.statements.compactMap { item in
            item.item.as(EnumDeclSyntax.self).flatMap(StringRawValueMapping.init)
        }
        guard mappings.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let source = RawValueSource(bytes: Array(file.contents.utf8), path: path, arguments: compilerArguments)
        return mappings.compactMap { mapping in
            guard mapping.hasSimpleRawConformance(path: path, arguments: compilerArguments),
                  mapping.usesStandardPatterns(source),
                  mapping.synthesizesSameMapping(source)
            else { return nil }
            let location = Location(file: file, position: mapping.declaration.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension StringRawValueMapping {
    func hasSimpleRawConformance(path: URL, arguments: [String]) -> Bool {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.cursorinfo"),
            "key.name": path.filepath,
            "key.sourcefile": path.filepath,
            "key.offset": Int64(declaration.name.positionAfterSkippingLeadingTrivia.utf8Offset),
            "key.compilerargs": arguments,
            "key.retrieve_symbol_graph": 1,
        ])
        guard let info = try? request.sendIfNotDisabled(), let usr = info["key.usr"] as? String,
              let data = info["key.symbol_graph"] as? String,
              let graph = try? JSONDecoder().decode(RawConformances.self, from: Data(data.utf8)) else { return false }
        let protocols = Set(graph.relationships.filter { $0.kind == "conformsTo" && $0.source == usr }.map(\.target))
        let allowed: Set<String> = ["s:SY", "s:SQ", "s:SH", "s:s8SendableP", "s:s15BitwiseCopyableP"]
        return protocols.contains("s:SY") && protocols.isSubset(of: allowed)
    }

    func usesStandardPatterns(_ source: RawValueSource) -> Bool {
        guard let body = initializer.body,
              let parameter = initializer.signature.parameterClause.parameters.onlyElement,
              let type = parameter.type.lastToken(viewMode: .sourceAccurate),
              source.isString(at: type.positionAfterSkippingLeadingTrivia.utf8Offset),
              patternLiterals.allSatisfy({ source.isString(at: $0.positionAfterSkippingLeadingTrivia.utf8Offset) })
        else { return false }
        var replacement = "{ "
        var operators = [Int]()
        let start = body.positionAfterSkippingLeadingTrivia.utf8Offset
        for literal in patternLiterals {
            replacement += "_ = " + literal.trimmedDescription + " "
            operators.append(start + replacement.utf8.count)
            replacement += "~= " + subject.text + "; "
        }
        replacement += "return nil }"
        let end = body.endPositionBeforeTrailingTrivia.utf8Offset
        return source.verify(start..<end, replacement: replacement) { file, args, source in
            let tree = Parser.parse(source: source)
            return operators.allSatisfy { offset in
                tree.token(at: AbsolutePosition(utf8Offset: offset))?.refersToStandardLibrarySymbol(
                    named: "~=(_:_:)", in: file, compilerArguments: args
                ) == true
            }
        }
    }

    func synthesizesSameMapping(_ source: RawValueSource) -> Bool {
        guard let inherited = declaration.inheritanceClause else { return false }
        let start = inherited.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = declaration.memberBlock.endPositionBeforeTrailingTrivia.utf8Offset
        let cases = entries.map { "case " + $0.name.text + " = " + $0.literal.trimmedDescription }
        let replacement = ": Swift.String { " + cases.joined(separator: "; ") + " }"
        return source.verify(start..<end, replacement: replacement) { file, args, _ in
            RawValueSource.isString(at: start + ": Swift.".utf8.count, path: file, arguments: args)
        }
    }
}

private struct RawValueSource {
    let bytes: [UInt8]
    let path: URL
    let arguments: [String]

    func verify(_ range: Range<Int>, replacement: String, check: (URL, [String], String) -> Bool) -> Bool {
        guard range.upperBound <= bytes.count else { return false }
        var revised = bytes
        revised.replaceSubrange(range, with: replacement.utf8)
        guard let source = String(bytes: revised, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            file.passesSourceKitTypeChecking(compilerArguments: args) && check(file, args, source)
        }
    }

    func isString(at offset: Int) -> Bool {
        Self.isString(at: offset, path: path, arguments: arguments)
    }

    static func isString(at offset: Int, path: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled())?["key.usr"] as? String == "s:SS"
    }
}

private struct RawConformances: Decodable {
    struct Relationship: Decodable {
        let kind: String
        let source: String
        let target: String
    }

    let relationships: [Relationship]
}
