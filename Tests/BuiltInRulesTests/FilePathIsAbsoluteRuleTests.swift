import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FilePathIsAbsoluteRuleTests {
    @Test
    func resolvesOnlySlashRootChecksOnSystemPaths() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_path_is_absolute"))
        let source = #"""
            import System
            typealias Location = FilePath
            func checks(_ path: Location) -> [Bool] {
                [path.string.hasPrefix("/"),
                 path.string.starts(with: "/"),
                 path.string.utf8.starts(with: "/".utf8),
                 path.string.first == "/",
                 47 == path.string.utf8.first,
                 path.starts(with: "/"),
                 path.isAbsolute,
                 path.string.hasPrefix("/tmp/"),
                 path.string.hasPrefix("//"),
                 path.string.first == "~"]
            }
            func combining() -> Bool { FilePath("/\u{301}name").string.hasPrefix("/") }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 7, 8, 9, 15])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesRawStringsURLsAndCustomPaths() throws {
        let config = try #require(makeConfig(nil, "file_path_is_absolute"))
        let source = #"""
            import Foundation
            struct FilePath { let string: String; var isAbsolute: Bool { false } }
            func checks(_ path: FilePath, url: URL, slash: String) -> [Bool] {
                [path.string.hasPrefix("/"), url.path.hasPrefix("/"), path.string.hasPrefix(slash),
                 url.absoluteString.starts(with: "/"), (path.string as NSString).isAbsolutePath]
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomPredicatesAndOptionalPaths() throws {
        let config = try #require(makeConfig(nil, "file_path_is_absolute"))
        let source = #"""
            import System
            extension String {
                func starts(with prefix: String) -> Bool { false }
            }
            func test(_ file: FilePath?, _ path: FilePath, _ prefix: String) -> [Bool?] {
                [file?.string.hasPrefix("/"), path.string.starts(with: "/"), path.string.hasPrefix(prefix)]
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
