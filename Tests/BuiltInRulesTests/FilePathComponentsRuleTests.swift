import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FilePathComponentsRuleTests {
    @Test
    func resolvesTypedComponentConversions() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_path_components"))
        let source = #"""
            import System
            import Foundation
            typealias Location = FilePath
            func parts(_ path: Location) -> [[FilePath.Component]] {
                [path.string.split(separator: "/").compactMap { FilePath.Component(String($0)) },
                 path.string.split(separator: "/").compactMap { s in System.FilePath.Component(Swift.String(s)) },
                 path.string.components(separatedBy: "/").compactMap(FilePath.Component.init(_:)),
                 path.string.components(separatedBy: "/").compactMap { part in return FilePath.Component(part) },
                 Swift.Array(path.components)]
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 6, 7, 8])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesPlainIdentifiersAndTransformations() throws {
        let config = try #require(makeConfig(nil, "file_path_components"))
        let source = #"""
            import System
            import Foundation
            func names(_ path: FilePath, _ label: String) -> [[FilePath.Component]] {
                [label.split(separator: "/").compactMap { FilePath.Component(String($0)) },
                 path.string.split(separator: "-").compactMap { FilePath.Component(String($0)) },
                 path.string.components(separatedBy: "/").compactMap { FilePath.Component($0.uppercased()) },
                 path.string.components(separatedBy: "/").compactMap { print($0); return FilePath.Component($0) },
                 path.string.components(separatedBy: "/").compactMap { _ in FilePath.Component("constant") }]
            }
            func emptyFields(_ route: String) -> [String] { route.components(separatedBy: "/") }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func rejectsOverloadedStringOperations() throws {
        let config = try #require(makeConfig(nil, "file_path_components"))
        let source = #"""
            import System
            import Foundation
            extension String {
                func components(separatedBy separator: String) -> [String] { ["synthetic"] }
            }
            func parts(_ path: FilePath) -> [FilePath.Component] {
                path.string.components(separatedBy: "/").compactMap(FilePath.Component.init(_:))
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
