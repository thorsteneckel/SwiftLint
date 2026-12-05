import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if canImport(SQLite3)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RawQueryFragmentRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksQueryTextAndRecognizesBindingsAndFiniteSchemaChoices() throws {
        let path = URL.cwd.appending(path: "Repository.swift")
        let code = """
            import SQLite3
            func rows(_ db: OpaquePointer?, by field: String) {
                var statement: OpaquePointer?
                let prefix = "SELECT ? AS label ORDER BY "
                _ = sqlite3_prepare_v2(db, prefix + field, -1, &statement, nil)
                _ = sqlite3_bind_text(statement, 1, field, -1, nil)
                guard ["label", "title"].contains(field) else { return }
                _ = sqlite3_prepare_v2(db, prefix + field, -1, &statement, nil)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let source = ["function": "Fixture.rows(_:by:)", "parameter": "field"]
        let settings: [String: Any] = ["fragment_parameters": [source], "allowed_fragments": ["label", "title"]]
        let rule = try RawQueryFragmentRule(configuration: settings)
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5])
    }
}
#endif
