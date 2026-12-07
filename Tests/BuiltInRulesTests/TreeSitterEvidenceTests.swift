import Foundation
import SwiftSyntax
import TestHelpers
import Testing
#if canImport(Darwin)
import Darwin
#endif

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

struct TreeSitterEvidenceTests {
    private let grammar = "tree-sitter-json"
    private let grammarRevision = "ee35a6ebefcef0c5c416c0d1ccec7370cfca5a24"
    private let runtimeRevision = "da6fe9beb4f7f67beb75914ca8e0d48ae48d6406"

    @Test
    func candidatesMapLiteralsToSwiftBytes() {
        let source = ##"""
            let prefix = "é"
            let a = Query(language: Language(language: tree_sitter_json()), data: Data("(missing_\u{6e}ode)".utf8))
            let b = Query(language: Language(language: tree_sitter_json()), data: Data(#"(missing_node)"#.utf8))
            let c = Query(language: language, data: Data("(missing_node)".utf8))
            """##
        let file = SwiftLintFile(contents: source)
        let visitor = TreeSitterEvidenceCandidateVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        #expect(visitor.candidates.count == 2)
        #expect(visitor.candidates.allSatisfy { String(data: $0.literal.data, encoding: .utf8) == "(missing_node)" })
        let bytes = Array(source.utf8)
        for candidate in visitor.candidates {
            #expect(bytes[candidate.sourceStart] == Character("(").asciiValue)
        }
    }

    @Test
    func combinedEscapesMapBackToLiteralSource() throws {
        // Keep the byte-offset fixture unchanged.
        // swiftlint:disable line_length
        let source = ##"""
            let a = Query(language: Language(language: tree_sitter_json()), data: Data("é\n\u{1F600}(missing)".utf8))
            let b = Query(language: Language(language: tree_sitter_json()), data: Data(#"é\#n\#u{1F600}(missing)"#.utf8))
            """##
        // swiftlint:enable line_length
        let visitor = TreeSitterEvidenceCandidateVisitor(viewMode: .sourceAccurate)
        visitor.walk(SwiftLintFile(contents: source).syntaxTree)
        #expect(visitor.candidates.count == 2)
        let sourceBytes = Array(source.utf8)
        let expected = Array("é\n😀(missing)".utf8)
        let decodedOffset = try #require(expected.firstIndex(of: Character("m").asciiValue!))
        for candidate in visitor.candidates {
            #expect(Array(candidate.literal.data) == expected)
            let sourceOffset = candidate.sourceStart + candidate.literal.sourceOffsets[decodedOffset]
            #expect(String(bytes: sourceBytes[sourceOffset..<(sourceOffset + 7)], encoding: .utf8) == "missing")
        }
        #expect(TreeSitterLiteralBytes(#"\u{}"#, rawPounds: 0) == nil)
        #expect(TreeSitterLiteralBytes(#"\u{D800}"#, rawPounds: 0) == nil)
        #expect(TreeSitterLiteralBytes(#"\q"#, rawPounds: 0) == nil)
        let literalBackslash = try #require(TreeSitterLiteralBytes(###"\#n"###, rawPounds: 2))
        #expect(String(data: literalBackslash.data, encoding: .utf8) == ##"\#n"##)
    }

    @Test
    func duplicateAlternativesRequireCompleteSimpleQuery() {
        func duplicate(_ query: String) -> Int? {
            TreeSitterDuplicateAlternatives.firstDuplicateOffset(in: Data(query.utf8))
        }
        #expect(duplicate("[(object) (object)]") == 10)
        #expect(duplicate("[(object) (array) (object)]") == 18)
        #expect(duplicate("[(object) (array)]") == nil)
        #expect(duplicate("[(object) @value (object) @value]") == 17)
        #expect(duplicate("[(object) @left (object) @right]") == nil)
        #expect(duplicate("[(object) @value (object)]") == nil)
        #expect(duplicate("[(object) @value (array) @value]") == nil)
        #expect(duplicate("[(object) @value (#eq? @value \"x\") (object) @value]") == nil)
        #expect(duplicate("[(object) @value (object) @value] (#eq? @value \"x\")") == nil)
        #expect(duplicate("[(object) (object)] @value") == nil)
        #expect(duplicate("[(object) (object)] (#eq? @value \"x\")") == nil)
        #expect(duplicate("[(object) (object name: (string))]") == nil)
        #expect(duplicate("[(object) (object)") == nil)
    }

    @Test
    func exactBytesAndGrammar() {
        let query = Data("(missing_node)".utf8)
        let entry = TreeSitterEvidence.Entry(
            queryBase64: query.base64EncodedString(), outcome: "node_type", errorOffset: 1
        )
        let evidence = TreeSitterEvidence(
            schemaVersion: 1, grammar: grammar, grammarRevision: grammarRevision,
            runtimeRevision: runtimeRevision, grammarABI: 14, entries: [entry]
        )
        func result(_ data: Data, revision: String = "ee35a6ebefcef0c5c416c0d1ccec7370cfca5a24")
            -> TreeSitterEvidence.Result {
            evidence.result(
                for: data, grammar: grammar, grammarRevision: revision, runtimeRevision: runtimeRevision, abi: 14
            )
        }
        #expect(result(query) == .invalidNode(1))
        #expect(result(Data("(missing_node) ".utf8)) == .unverified)
        #expect(result(query, revision: "different") == .unverified)
        #expect(evidence.result(for: query, grammar: grammar, grammarRevision: grammarRevision,
                                runtimeRevision: runtimeRevision, abi: 15) == .unverified)
    }

    @Test
    func escapedAndRawLiteralOffsets() throws {
        let escaped = try #require(TreeSitterLiteralBytes(#"\u{e9}(missing)"#, rawPounds: 0))
        #expect(String(data: escaped.data, encoding: .utf8) == "é(missing)")
        #expect(escaped.sourceOffsets[0] == 0)
        #expect(escaped.sourceOffsets[1] == 0)
        #expect(escaped.sourceOffsets[3] == 7)
        let raw = try #require(TreeSitterLiteralBytes(##"\n(\#u{e9})"##, rawPounds: 1))
        #expect(String(data: raw.data, encoding: .utf8) == "\\n(é)")
        #expect(raw.sourceOffsets[3] == 3)
        #expect(raw.sourceOffsets[4] == 3)
        #expect(TreeSitterLiteralBytes(#"\(expression)"#, rawPounds: 0) == nil)
    }

    #if canImport(Darwin)
    @Test(.temporaryDirectory)
    func evidenceFileMustBeSmallRegularFile() throws {
        let regular = URL.cwd.appending(path: "evidence.json")
        let symlink = URL.cwd.appending(path: "link")
        let fifo = URL.cwd.appending(path: "pipe")
        let oversized = URL.cwd.appending(path: "large")
        try Data("{}".utf8).write(to: regular)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: regular)
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(FileManager.default.createFile(atPath: oversized.path, contents: nil))
        let handle = try FileHandle(forWritingTo: oversized)
        try handle.truncate(atOffset: UInt64(TreeSitterEvidenceFile.maximumBytes + 1))
        try handle.close()
        #expect(TreeSitterEvidenceFile.read(from: regular) == Data("{}".utf8))
        #expect(TreeSitterEvidenceFile.read(from: symlink) == nil)
        #expect(TreeSitterEvidenceFile.read(from: fifo) == nil)
        #expect(TreeSitterEvidenceFile.read(from: oversized) == nil)
    }
    #endif

    @Test
    func invalidOrAmbiguousRecordsAreUnverified() {
        let query = Data("(é)".utf8)
        let encoded = query.base64EncodedString()
        let duplicate = TreeSitterEvidence.Entry(queryBase64: encoded, outcome: "valid", errorOffset: nil)
        let evidence = TreeSitterEvidence(
            schemaVersion: 1, grammar: grammar, grammarRevision: grammarRevision,
            runtimeRevision: runtimeRevision, grammarABI: 14, entries: [duplicate, duplicate]
        )
        #expect(evidence.result(for: query, grammar: grammar, grammarRevision: grammarRevision,
                                runtimeRevision: runtimeRevision, abi: 14) == .unverified)
        let scalarMiddle = TreeSitterEvidence.Entry(queryBase64: encoded, outcome: "field", errorOffset: 2)
        let malformed = TreeSitterEvidence(
            schemaVersion: 1, grammar: grammar, grammarRevision: grammarRevision,
            runtimeRevision: runtimeRevision, grammarABI: 14, entries: [scalarMiddle]
        )
        #expect(malformed.result(for: query, grammar: grammar, grammarRevision: grammarRevision,
                                 runtimeRevision: runtimeRevision, abi: 14) == .unverified)
        let invalidUTF8 = Data([0xFF])
        let invalidEntry = TreeSitterEvidence.Entry(
            queryBase64: invalidUTF8.base64EncodedString(), outcome: "valid", errorOffset: nil
        )
        let invalidEncoding = TreeSitterEvidence(
            schemaVersion: 1, grammar: grammar, grammarRevision: grammarRevision,
            runtimeRevision: runtimeRevision, grammarABI: 14, entries: [invalidEntry]
        )
        #expect(invalidEncoding.result(for: invalidUTF8, grammar: grammar, grammarRevision: grammarRevision,
                                       runtimeRevision: runtimeRevision, abi: 14) == .unverified)
        let outOfRange = TreeSitterEvidence.Entry(queryBase64: encoded, outcome: "field", errorOffset: query.count)
        let invalid = TreeSitterEvidence(
            schemaVersion: 1, grammar: grammar, grammarRevision: grammarRevision,
            runtimeRevision: runtimeRevision, grammarABI: 14, entries: [outOfRange]
        )
        #expect(invalid.result(for: query, grammar: grammar, grammarRevision: grammarRevision,
                               runtimeRevision: runtimeRevision, abi: 14) == .unverified)
    }
}
