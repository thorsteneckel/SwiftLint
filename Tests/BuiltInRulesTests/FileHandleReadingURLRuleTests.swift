import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileHandleReadingURLRuleTests {
    @Test
    func verifiesLocalURLsAndPreservesFailureHandling() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_handle_reading_url"))
        let source = #"""
            import Foundation
            func read(_ path: String, _ arbitrary: URL) {
                let name = "data%2F 🌱"
                let direct = URL(fileURLWithPath: name)
                let alias = direct
                _ = FileHandle(forReadingAtPath: alias.path)
                let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("input")
                _ = FileHandle(forReadingAtPath: temporary.path)
                let nul = URL(fileURLWithPath: "file\u{0}tail")
                _ = FileHandle(forReadingAtPath: nul.path)
                let dynamic = URL(fileURLWithPath: path)
                _ = FileHandle(forReadingAtPath: dynamic.path)
                let remoteBase = URL(fileURLWithPath: "input", relativeTo: arbitrary)
                _ = FileHandle(forReadingAtPath: remoteBase.path)
                _ = FileHandle(forReadingAtPath: arbitrary.path)
                var mutable = direct
                mutable = arbitrary
                _ = FileHandle(forReadingAtPath: mutable.path)
                _ = FileHandle(forWritingAtPath: direct.path)
                let modern = URL(filePath: "input")
                _ = FileHandle(forReadingAtPath: modern.path)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [6, 8, 21])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func ignoresAnUnrelatedPathBasedInitializer() throws {
        let config = try #require(makeConfig(nil, "file_handle_reading_url"))
        let source = #"""
            import Foundation
            struct FileHandle { init(forReadingAtPath path: String) {} }
            let url = URL(fileURLWithPath: "input")
            let value = FileHandle(forReadingAtPath: url.path)
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
