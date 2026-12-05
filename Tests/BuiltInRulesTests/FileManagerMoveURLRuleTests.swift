import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileManagerMoveURLRuleTests {
    @Test
    func resolvesBothURLsIncludingAliasesAndDirectoryHints() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_manager_move_url"))
        let source = #"""
            import Foundation
            func move() throws {
                let folder = FileManager.default.temporaryDirectory
                let source = folder.appendingPathComponent("source%2F")
                let dest = Foundation.URL(fileURLWithPath: "子/δ", isDirectory: true)
                let manager = FileManager()
                let alias = dest
                try manager.moveItem(atPath: source.path, toPath: alias.path)
                try? FileManager.default.moveItem(atPath: alias.path, toPath: source.path)
                try Foundation.FileManager().moveItem(
                    atPath: URL(fileURLWithPath: "old").path, toPath: URL(filePath: "new").path)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [8, 9, 10])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesInjectedPathsManagersAndPOSIXRenames() throws {
        let config = try #require(makeConfig(nil, "file_manager_move_url"))
        let source = #"""
            import Foundation
            import Darwin
            func move(_ manager: FileManager, _ arbitrary: URL, _ name: String) throws {
                let fixed = URL(fileURLWithPath: "target")
                let remote = URL(string: "https://example.com/from")!
                let unknown = URL(fileURLWithPath: name)
                try manager.moveItem(atPath: fixed.path, toPath: fixed.path)
                try FileManager().moveItem(atPath: fixed.path, toPath: arbitrary.path)
                try FileManager().moveItem(atPath: remote.path, toPath: fixed.path)
                try FileManager().moveItem(atPath: unknown.path, toPath: fixed.path)
                try FileManager().moveItem(atPath: name, toPath: fixed.path)
                try FileManager().moveItem(at: fixed, to: fixed)
                _ = Darwin.rename(fixed.path, fixed.path)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesShadowedMoveOperations() throws {
        let config = try #require(makeConfig(nil, "file_manager_move_url"))
        let source = #"""
            import Foundation
            struct FileManager {
                func moveItem(atPath source: String, toPath target: String) throws {}
                func moveItem(at source: URL, to target: URL) throws {}
            }
            let source = URL(fileURLWithPath: "from")
            let destination = URL(fileURLWithPath: "to")
            try FileManager().moveItem(atPath: source.path, toPath: destination.path)
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
