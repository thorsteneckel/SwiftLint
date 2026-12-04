import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileManagerSymbolicLinkURLRuleTests {
    @Test
    func findsBothResolvedURLPaths() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_manager_symbolic_link_url"))
        let source = #"""
            import Foundation
            func make() throws {
                let folder = FileManager.default.temporaryDirectory
                let link = folder.appendingPathComponent("current")
                let file = URL(fileURLWithPath: "file#%?/版本", isDirectory: false)
                let destination = file
                try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: destination.path)
                let manager = FileManager()
                try? manager.createSymbolicLink(atPath: link.path, withDestinationPath: file.path)
                try manager.createSymbolicLink(atPath: link.path, withDestinationPath: URL(filePath: "missing").path)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [7, 9, 10])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesRelativeTargetsAndUnknownFileLocations() throws {
        let config = try #require(makeConfig(nil, "file_manager_symbolic_link_url"))
        let source = #"""
            import Foundation
            import Darwin
            func link(_ arbitrary: URL, manager: FileManager, relative: String) throws {
                let item = URL(fileURLWithPath: "current")
                let file = URL(fileURLWithPath: "version")
                try FileManager().createSymbolicLink(atPath: item.path, withDestinationPath: "../version")
                try FileManager().createSymbolicLink(atPath: item.path, withDestinationPath: relative)
                try FileManager().createSymbolicLink(atPath: item.path, withDestinationPath: file.relativePath)
                try FileManager().createSymbolicLink(atPath: arbitrary.path, withDestinationPath: file.path)
                try FileManager().createSymbolicLink(atPath: item.path, withDestinationPath: arbitrary.path)
                try manager.createSymbolicLink(atPath: item.path, withDestinationPath: file.path)
                try FileManager().createSymbolicLink(at: item, withDestinationURL: file)
                _ = Darwin.symlink(relative, item.path)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomPathOperations() throws {
        let config = try #require(makeConfig(nil, "file_manager_symbolic_link_url"))
        let source = #"""
            import Foundation
            struct FileManager {
                func createSymbolicLink(atPath path: String, withDestinationPath destination: String) throws {}
            }
            let item = URL(fileURLWithPath: "current")
            let file = URL(fileURLWithPath: "version")
            try FileManager().createSymbolicLink(atPath: item.path, withDestinationPath: file.path)
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
