import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectoryPathPrefixRuleTests {
    #if os(macOS)
        @Test
        func recognizesLexicalContainmentAndCheckedFileURLs() throws {
            let config = try #require(makeConfig(["severity": "error"], "directory_path_prefix"))
            let source = #"""
                import Foundation
                import System
                func isDescendant(_ child: FilePath, of root: FilePath) -> Bool {
                    child.string.hasPrefix(root.string)
                }
                func isContainedInDirectory(_ child: URL, _ root: URL) -> Bool {
                    guard child.isFileURL, root.isFileURL else { return false }
                    return child.path.hasPrefix(root.path)
                }
                func isSubdirectory(_ child: URL, of root: URL) -> Bool {
                    guard child.isFileURL && root.isFileURL else { return false }
                    return child.path.hasPrefix(root.path)
                }
                func isDescendantOrEqual(_ child: FilePath, _ root: FilePath) -> Bool {
                    child.root == root.root && child.components.starts(with: root.components)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 8, 12])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func distinguishesFoundationRelationshipClassifications() throws {
            let config = try #require(makeConfig(["severity": "error"], "directory_path_prefix"))
            let source = #"""
                import Foundation
                func relationship(_ child: URL, root: URL) -> FileManager.URLRelationship {
                    guard child.isFileURL, root.isFileURL else { return .other }
                    return child.path.hasPrefix(root.path) ? .contains : .other
                }
                func classify() -> FileManager.URLRelationship {
                    let child = URL(fileURLWithPath: "/tmp/Notebook")
                    let root = URL(fileURLWithPath: "/tmp/Note", isDirectory: true)
                    if child.path.hasPrefix(root.path) { return .contains }
                    return .other
                }
                func conditional(_ child: URL, root: URL) -> FileManager.URLRelationship {
                    guard child.isFileURL, root.isFileURL else { return .other }
                    return if child.path.hasPrefix(root.path) { .contains } else { .other }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 9, 14])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsStringMatchingNetworkURLsAndExistingRelationshipQueries() throws {
            let config = try #require(makeConfig(["severity": "error"], "directory_path_prefix"))
            let source = #"""
                import Foundation
                import System
                func isDescendant(_ value: String, _ prefix: String) -> Bool { value.hasPrefix(prefix) }
                func matchesFilenamePrefix(_ child: FilePath, _ root: FilePath) -> Bool {
                    child.string.hasPrefix(root.string)
                }
                func isSubdirectory(_ child: URL, of base: URL) -> Bool { child.path.hasPrefix(base.path) }
                func isDescendantOf(_ child: URL, _ root: URL) -> Bool {
                    guard child.isFileURL else { return false }
                    return child.path.hasPrefix(root.path)
                }
                func isContainedInDirectory(_ child: URL, _ root: URL) -> Bool {
                    guard child.isFileURL, root.isFileURL else { return false }
                    return child.path.hasPrefix(root.path + "/")
                }
                func relation(_ a: URL, _ b: URL) throws -> FileManager.URLRelationship {
                    var value = FileManager.URLRelationship.other
                    try FileManager.default.getRelationship(&value, ofDirectoryAt: a, toItemAt: b)
                    return value
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func skipsCustomTypesAndMutableOrComputedOrigins() throws {
            let config = try #require(makeConfig(["severity": "error"], "directory_path_prefix"))
            let source = #"""
                import Foundation
                import System
                enum Relation { case contains, other }
                func relation(_ child: FilePath, _ root: FilePath) -> Relation {
                    child.string.hasPrefix(root.string) ? .contains : .other
                }
                func isDescendant(_ child: FilePath, of root: FilePath) -> Any { child.string.hasPrefix(root.string) }
                struct NamedPath { let string: String }
                func isDescendant(_ child: NamedPath, root: NamedPath) -> Bool { child.string.hasPrefix(root.string) }
                var root: URL { URL(string: "https://example.com/")! }
                func isSubdirectory(_ child: URL) -> Bool {
                    guard root.isFileURL, child.isFileURL else { return false }
                    return child.path.hasPrefix(root.path)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
