import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RelativeFileURLBaseRuleTests {
    #if os(macOS)
        @Test
        func checksLiteralAndTypeCheckedRelativePaths() throws {
            let config = try #require(makeConfig(["severity": "error"], "relative_file_url_base"))
            let source = #"""
                import Foundation
                import System
                typealias DirectoryURL = URL
                func config(relativeTo directory: DirectoryURL) -> URL {
                    URL(fileURLWithPath: "config/sample%.json", isDirectory: false).absoluteURL
                }
                func payload(relativeTo location: URL) -> URL? {
                    guard location.isFileURL, location.hasDirectoryPath else { return nil }
                    return Foundation.URL(filePath: "相片/items", directoryHint: .notDirectory)
                }
                func path(_ name: FilePath, relativeTo base: URL) -> String? {
                    guard base.isFileURL && name.isRelative else { return nil }
                    return URL(fileURLWithPath: name.string).path
                }
                func resource(_ name: FilePath, relativeTo base: URL) -> URL? {
                    guard !name.isAbsolute else { return nil }
                    return URL(filePath: name.string, directoryHint: .inferFromPath)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 9, 13, 17])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("Validate") })
            #expect(results.contains { $0.reason.contains("the supplied base URL") })
        }

        @Test
        func retainsAbsoluteInputsExplicitBasesAndWorkingDirectoryContracts() throws {
            let config = try #require(makeConfig(["severity": "error"], "relative_file_url_base"))
            let source = #"""
                import Foundation
                import System
                func a(relativeTo b: URL) -> URL { URL(fileURLWithPath: "/etc/config") }
                func home(relativeTo b: URL) -> URL { URL(fileURLWithPath: "~/file") }
                func foreign(relativeTo b: URL) -> URL { URL(fileURLWithPath: "C:\\file") }
                func web(relativeTo b: URL) -> URL? { URL(string: "resource", relativeTo: b) }
                func explicit(relativeTo b: URL) -> URL { URL(fileURLWithPath: "config", relativeTo: nil) }
                func uncategorized(_ b: URL) -> URL { URL(fileURLWithPath: "config") }
                func dynamic(_ name: FilePath, relativeTo b: URL) -> URL { URL(filePath: name.string) }
                func changesDirectory(relativeTo b: URL) -> URL {
                    _ = FileManager.default.changeCurrentDirectoryPath(b.path)
                    return URL(fileURLWithPath: "config")
                }
                func knownDynamic(_ name: FilePath, _ other: FilePath, relativeTo b: URL) -> URL? {
                    guard other.isRelative else { return nil }
                    return URL(filePath: name.string)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func requiresActualFoundationTypesAndAnUnusedBase() throws {
            let config = try #require(makeConfig(["severity": "error"], "relative_file_url_base"))
            let source = #"""
                import Foundation
                struct ForeignURL {
                    init(fileURLWithPath: String, relativeTo: URL? = nil) {}
                }
                enum WrongBase {}
                func wrong(relativeTo base: WrongBase) -> URL { URL(fileURLWithPath: "config") }
                func custom(relativeTo base: URL) -> ForeignURL { ForeignURL(fileURLWithPath: "config") }
                func ambiguous(relativeTo base: URL?) -> URL { URL(fileURLWithPath: "config") }
                func explicit(relativeTo base: URL) -> URL {
                    URL(fileURLWithPath: "config", isDirectory: base.hasDirectoryPath)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func keepsTheOriginalWhenAnExplicitBaseWouldSelectAProjectOverload() throws {
            let config = try #require(makeConfig(nil, "relative_file_url_base"))
            let source = #"""
                import Foundation
                extension URL {
                    init(fileURLWithPath name: String, relativeTo base: URL) { self = base }
                }
                func config(relativeTo base: URL) -> URL { URL(fileURLWithPath: "config.json") }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func skipsAComputedPathThatCouldChangeAfterTheGuard() throws {
            let config = try #require(makeConfig(["severity": "error"], "relative_file_url_base"))
            let source = #"""
                import Foundation
                import System
                var dynamicPath: FilePath { FilePath("/computed") }
                func config(relativeTo base: URL) -> URL? {
                    guard dynamicPath.isRelative else { return nil }
                    return URL(filePath: dynamicPath.string)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
