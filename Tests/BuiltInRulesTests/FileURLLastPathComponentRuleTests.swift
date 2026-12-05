import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileURLLastPathComponentRuleTests {
    @Test
    func checksLiteralNamesAndRootSemantics() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_url_last_path_component"))
        let source = #"""
            import Foundation
            let name = "photo%2F数字.jpg"
            let location = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            let url = location
            let cocoa = (url.path as NSString).lastPathComponent
            let components = url.path.components(separatedBy: "/").last ?? ""
            let split = url.path.split(separator: "/").last.map(Swift.String.init) ?? ""
            let paths = url.pathComponents.last ?? ""
            let root = URL(fileURLWithPath: "/")
            let a = root.pathComponents.last ?? ""
            let b = root.path.components(separatedBy: "/").last ?? ""
            let c = root.path.split(separator: "/").last.map(String.init) ?? ""
            let trailing = URL(fileURLWithPath: "/tmp/album///")
            let d = trailing.path.components(separatedBy: "/").last ?? ""
            let optional = url.pathComponents.last
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 6, 7, 8, 10, 14])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func resolvesEncodedFileURLPathsIndependentlyOfTheirQueries() throws {
        let config = try #require(makeConfig(nil, "file_url_last_path_component"))
        let source = #"""
            import Foundation
            let encoded = URL(string: "file:///tmp/one%2Ftwo?other/word")!
            let a = encoded.pathComponents.last ?? ""
            let b = encoded.path.components(separatedBy: "/").last ?? ""
            let c = (encoded.path as NSString).lastPathComponent
            let plain = URL(string: "file:///tmp/one%20two?ignored/word")!
            let d = plain.pathComponents.last ?? ""
            let web = URL(string: "https://example.com/tmp/one%2Ftwo?query")!
            let e = (web.path as NSString).lastPathComponent
            let server = URL(string: "file://example.com/etc/hosts")!
            let f = server.pathComponents.last ?? ""
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 7])
    }

    @Test
    func preservesCustomOperationsAndTextIdentifiers() throws {
        let config = try #require(makeConfig(nil, "file_url_last_path_component"))
        let source = #"""
            import Foundation
            extension String {
                func components(separatedBy sep: String) -> [String] { ["custom"] }
            }
            let url = URL(fileURLWithPath: "/tmp/file")
            let selected = url.path.components(separatedBy: "/").last ?? ""
            func name(_ url: URL) -> String { (url.path as NSString).lastPathComponent }
            let plain = "prefix/data".split(separator: "/").last.map(String.init) ?? ""
            let optional = url.path.split(separator: "/").last
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
