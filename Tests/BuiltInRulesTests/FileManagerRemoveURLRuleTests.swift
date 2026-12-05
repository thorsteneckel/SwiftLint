import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileManagerRemoveURLRuleTests {
    @Test
    func resolvesTheManagerAndFileURLWithoutChangingTheErrorContract() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_manager_remove_url"))
        let source = #"""
            import Foundation
            func clean(_ anyURL: URL, _ supplied: FileManager, _ name: String) throws {
                let manager = FileManager()
                let alias = manager
                let literal = "files/🌱%2F"
                let url = Foundation.URL(fileURLWithPath: literal)
                let other = FileManager.default.temporaryDirectory.appendingPathComponent("child")
                try alias.removeItem(atPath: url.path)
                try? FileManager.default.removeItem(atPath: other.path)
                try Foundation.FileManager().removeItem(atPath: URL(filePath: "log").path)
                try supplied.removeItem(atPath: url.path)
                try alias.removeItem(atPath: anyURL.path)
                try alias.removeItem(atPath: URL(fileURLWithPath: name).path)
                try alias.removeItem(atPath: URL(fileURLWithPath: "a\0b").path)
                try alias.removeItem(atPath: URL(fileURLWithPath: "child", relativeTo: anyURL).path)
                try alias.removeItem(at: url)
                try alias.removeItem(atPath: name)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [8, 9, 10])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesCustomRemovalAndFileOnlyOperations() throws {
        let config = try #require(makeConfig(nil, "file_manager_remove_url"))
        let source = #"""
            import Foundation
            struct FileManager {
                static let `default` = Self()
                func removeItem(atPath path: String) throws {}
            }
            func unlink(_ path: String) {}
            func clean() throws {
                let url = URL(fileURLWithPath: "cache")
                try FileManager.default.removeItem(atPath: url.path)
                unlink(url.path)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
