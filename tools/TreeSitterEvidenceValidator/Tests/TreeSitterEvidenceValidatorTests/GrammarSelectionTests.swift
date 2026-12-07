import XCTest
import TreeSitter
@testable import TreeSitterEvidenceValidator

final class GrammarSelectionTests: XCTestCase {
    private let revision = String(repeating: "a", count: 40)

    func testBuiltInAndExplicitGrammarArguments() throws {
        let builtIn = try GrammarArguments.parse(["query.scm"])
        XCTAssertNil(builtIn.external)
        XCTAssertEqual(builtIn.queries, ["query.scm"])
        let explicit = try GrammarArguments.parse([
            "--grammar-library", "/tmp/grammar.dylib", "--grammar-symbol", "tree_sitter_example",
            "--grammar-name", "tree-sitter-example", "--grammar-revision", revision, "--", "query.scm",
        ])
        XCTAssertEqual(explicit.external?.library, "/tmp/grammar.dylib")
        XCTAssertEqual(explicit.external?.symbol, "tree_sitter_example")
        XCTAssertEqual(explicit.external?.name, "tree-sitter-example")
        XCTAssertEqual(explicit.external?.revision, revision)
        XCTAssertEqual(explicit.queries, ["query.scm"])
    }

    func testRejectsIncompleteAmbiguousAndInvalidContracts() {
        let prefix = ["--grammar-library", "/tmp/grammar.dylib", "--grammar-symbol", "tree_sitter_example",
                      "--grammar-name", "tree-sitter-example", "--grammar-revision", revision, "--"]
        XCTAssertThrowsError(try GrammarArguments.parse([]))
        XCTAssertThrowsError(try GrammarArguments.parse(["--grammar-symbol", "tree_sitter_example", "query"]))
        XCTAssertThrowsError(try GrammarArguments.parse(prefix))
        var relative = prefix + ["query"]
        relative[1] = "relative.dylib"
        XCTAssertThrowsError(try GrammarArguments.parse(relative))
        var symbol = prefix + ["query"]
        symbol[3] = "symbol/invalid"
        XCTAssertThrowsError(try GrammarArguments.parse(symbol))
        var version = prefix + ["query"]
        version[7] = "unverified"
        XCTAssertThrowsError(try GrammarArguments.parse(version))
    }

    func testMissingLibraryAndBundledGrammar() throws {
        let arguments = try GrammarArguments.parse([
            "--grammar-library", "/definitely/missing/grammar.dylib", "--grammar-symbol", "tree_sitter_example",
            "--grammar-name", "tree-sitter-example", "--grammar-revision", revision, "--", "query",
        ])
        XCTAssertThrowsError(try LoadedGrammar(arguments.external))
        let grammar = try LoadedGrammar(nil)
        XCTAssertEqual(grammar.name, "tree-sitter-json")
        XCTAssertGreaterThanOrEqual(ts_language_abi_version(grammar.language),
                                    UInt32(TREE_SITTER_MIN_COMPATIBLE_LANGUAGE_VERSION))
    }
}
