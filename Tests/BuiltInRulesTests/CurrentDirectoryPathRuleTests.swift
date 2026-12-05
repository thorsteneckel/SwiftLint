import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct CurrentDirectoryPathRuleTests {
    @Test
    func checksEachLookupAroundAChangedWorkingDirectory() throws {
        let config = try #require(makeConfig(["severity": "error"], "current_directory_path"))
        let source = #"""
            import Foundation
            func capture(_ directory: String) {
                let before = URL.currentDirectory().path
                guard FileManager.default.changeCurrentDirectoryPath(directory) else { return }
                let after = Foundation.URL(fileURLWithPath: ".").path
                let lookup = URL(filePath: ".").path
                _ = (before, after, lookup)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [3, 5, 6])
        #expect(results.allSatisfy { $0.severity == .error && $0.reason.contains(#"use "." if it is empty"#) })
    }

    @Test
    func preservesDistinctPathsAndCustomDeclarations() throws {
        let config = try #require(makeConfig(nil, "current_directory_path"))
        let source = #"""
            import Foundation
            struct URL {
                var path: String { "custom" }
                init(fileURLWithPath path: String) {}
                static func currentDirectory() -> Self { Self(fileURLWithPath: "") }
            }
            func inspect(_ base: Foundation.URL, _ name: String) {
                _ = URL.currentDirectory().path
                _ = URL(fileURLWithPath: ".").path
                _ = Foundation.URL.currentDirectory().path(percentEncoded: false)
                _ = Foundation.URL(fileURLWithPath: ".").standardizedFileURL.path
                _ = Foundation.URL(fileURLWithPath: ".", relativeTo: base).path
                _ = Foundation.URL(filePath: ".", directoryHint: .notDirectory).path
                _ = Foundation.URL(fileURLWithPath: name).path
                _ = Foundation.URL(fileURLWithPath: "..").path
                _ = FileManager.default.currentDirectoryPath
                _ = Bundle.main.bundleURL.path
                _ = ProcessInfo.processInfo.environment["PWD"]
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesLookupsWhenTheRecommendedManagerIsShadowed() throws {
        let config = try #require(makeConfig(nil, "current_directory_path"))
        let source = #"""
            import Foundation
            enum Foundation {
                enum FileManager {
                    struct Manager { let currentDirectoryPath: String = "fixture" }
                    static let `default` = Manager()
                }
            }
            let directory = URL.currentDirectory().path
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
