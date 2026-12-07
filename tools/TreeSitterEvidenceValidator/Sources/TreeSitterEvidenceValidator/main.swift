import Foundation
import TreeSitter

private struct Evidence: Encodable {
    struct Entry: Encodable {
        let queryBase64: String
        let outcome: String
        let errorOffset: UInt32?
    }
    let schemaVersion = 1
    let grammar: String
    let grammarRevision: String
    let runtimeRevision = "da6fe9beb4f7f67beb75914ca8e0d48ae48d6406"
    let grammarABI: UInt32
    let entries: [Entry]
}

enum ValidatorError: Error { case missingInput, invalidInput, inputTooLarge, invalidUTF8, incompatibleGrammar }

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard !arguments.isEmpty else { throw ValidatorError.missingInput }
    let options = try GrammarArguments.parse(arguments)
    let paths = options.queries
    guard paths.count <= 512 else { throw ValidatorError.inputTooLarge }
    let grammar = try LoadedGrammar(options.external)
    defer { withExtendedLifetime(grammar) {} }
    let language = grammar.language
    let abi = ts_language_abi_version(language)
    guard abi >= TREE_SITTER_MIN_COMPATIBLE_LANGUAGE_VERSION, abi <= TREE_SITTER_LANGUAGE_VERSION else {
        throw ValidatorError.incompatibleGrammar
    }
    var totalBytes = 0
    let entries = try paths.map { path -> Evidence.Entry in
        let data = try QueryInput.read(path: path)
        totalBytes += data.count
        guard totalBytes <= 2 * QueryInput.maximumBytes else { throw ValidatorError.inputTooLarge }
        guard UInt64(data.count) <= UInt64(UInt32.max) else { throw ValidatorError.inputTooLarge }
        guard String(data: data, encoding: .utf8) != nil else { throw ValidatorError.invalidUTF8 }
        var offset: UInt32 = 0
        var error = TSQueryErrorNone
        let terminated = Array(data) + [0]
        let query = terminated.withUnsafeBufferPointer { bytes in
            bytes.baseAddress!.withMemoryRebound(to: CChar.self, capacity: bytes.count) {
                ts_query_new(language, $0, UInt32(data.count), &offset, &error)
            }
        }
        if let query {
            ts_query_delete(query)
            return Evidence.Entry(queryBase64: data.base64EncodedString(), outcome: "valid", errorOffset: nil)
        }
        let outcome: String
        switch error {
        case TSQueryErrorNodeType: outcome = "node_type"
        case TSQueryErrorField: outcome = "field"
        default: outcome = "other_error"
        }
        return Evidence.Entry(queryBase64: data.base64EncodedString(), outcome: outcome, errorOffset: offset)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let evidence = Evidence(grammar: grammar.name, grammarRevision: grammar.revision, grammarABI: abi, entries: entries)
    FileHandle.standardOutput.write(try encoder.encode(evidence))
    FileHandle.standardOutput.write(Data("\n".utf8))
} catch {
    FileHandle.standardError.write(Data("tree-sitter-evidence-validator: \(error)\n".utf8))
    exit(1)
}
