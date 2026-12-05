import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileURLParentDirectoryRuleTests {
    @Test
    func preservesTheRequestedResultType() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_url_parent_directory"))
        let source = #"""
            import Foundation
            let name = "/tmp/photos/子%2F#?.jpg"
            let location = URL(fileURLWithPath: name)
            let file = location
            let text = (file.path as NSString).deletingLastPathComponent
            let directory = Foundation.URL(
                fileURLWithPath: (file.path as NSString).deletingLastPathComponent, isDirectory: true)
            let hint = URL(fileURLWithPath: (file.path as NSString).deletingLastPathComponent, isDirectory: false)
            let root = URL(filePath: "/")
            let parent = (root.path as NSString).deletingLastPathComponent
            let trailing = URL(fileURLWithPath: "/tmp/photos/item///")
            let folder = (trailing.path as NSString).deletingLastPathComponent
            func factory() -> URL.Type { print("effect"); return URL.self }
            let dynamic = factory().init(
                fileURLWithPath: (file.path as NSString).deletingLastPathComponent, isDirectory: true)
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 6, 8, 10, 12, 15])
        #expect(results.allSatisfy { $0.severity == .error })
        #expect(results.filter { $0.reason == "Use deletingLastPathComponent() on the file URL" }.count == 1)
    }

    @Test
    func keepsRelativeBaseURLsAndDistinctParents() throws {
        let config = try #require(makeConfig(nil, "file_url_parent_directory"))
        let source = #"""
            import Foundation
            func parent(_ arbitrary: URL, _ text: String) {
                let relative = URL(fileURLWithPath: "one/two")
                let doubled = URL(fileURLWithPath: "//one/two")
                let dotdot = URL(fileURLWithPath: "/tmp/folder/..")
                let query = URL(string: "file:///tmp/one%2Ftwo?other/word")!
                let web = URL(string: "https://example.com/a%2Fb")!
                _ = URL(fileURLWithPath: (relative.path as NSString).deletingLastPathComponent, isDirectory: true)
                _ = (doubled.path as NSString).deletingLastPathComponent
                _ = (dotdot.path as NSString).deletingLastPathComponent
                _ = (query.path as NSString).deletingLastPathComponent
                _ = (web.path as NSString).deletingLastPathComponent
                _ = (arbitrary.path as NSString).deletingLastPathComponent
                _ = (text as NSString).deletingLastPathComponent
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
