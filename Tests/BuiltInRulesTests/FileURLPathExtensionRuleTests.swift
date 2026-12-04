import SwiftLintCore
import TestHelpers
import Testing

#if canImport(Darwin)
@Suite(.rulesRegistered)
struct FileURLPathExtensionRuleTests {
    @Test
    func checksFinalSuffixAndExactStringType() throws {
        let config = try #require(makeConfig(["severity": "error"], "file_url_path_extension"))
        let source = #"""
            import Foundation
            let name = "cache.tar.数字"
            let location = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            let url = location
            let a = (url.path as NSString).pathExtension
            let b = url.path.components(separatedBy: ".").last ?? ""
            let c = url.lastPathComponent.split(separator: ".").last.map(Swift.String.init) ?? ""
            let d = url.path.split(separator: ".").last
            let e = url.path.components(separatedBy: ".").last
            let f = url.path.components(separatedBy: ".").first ?? ""
            let g = url.path.components(separatedBy: ".").last ?? "none"
            let h = url.pathExtension
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 6, 7])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesHiddenNamesParentDotsEmptyFieldsAndDynamicPaths() throws {
        let config = try #require(makeConfig(nil, "file_url_path_extension"))
        let source = #"""
            import Foundation
            func suffix(_ arbitrary: URL, _ part: String) {
                let plain = URL(fileURLWithPath: "parent.ext/README")
                let hidden = URL(fileURLWithPath: ".gitignore")
                let trailing = URL(fileURLWithPath: "file.")
                let space = URL(fileURLWithPath: "photo.jpeg ")
                let unknown = URL(fileURLWithPath: part)
                _ = plain.path.components(separatedBy: ".").last ?? ""
                _ = hidden.lastPathComponent.split(separator: ".").last.map(String.init) ?? ""
                _ = trailing.path.split(separator: ".").last.map(String.init) ?? ""
                _ = trailing.path.components(separatedBy: ".").last ?? ""
                _ = space.path.components(separatedBy: ".").last ?? ""
                _ = (arbitrary.path as NSString).pathExtension
                _ = unknown.path.components(separatedBy: ".").last ?? ""
                let root = URL(fileURLWithPath: "/")
                _ = (root.path as NSString).pathExtension
                _ = root.path.components(separatedBy: ".").last ?? ""
            }
            """#
        let result = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(result.compactMap(\.location.line) == [11, 16])
    }

    @Test
    func respectsCustomSplitting() throws {
        let config = try #require(makeConfig(nil, "file_url_path_extension"))
        let source = #"""
            import Foundation
            extension String {
                func components(separatedBy separator: String) -> [String] { ["fixture"] }
            }
            let url = URL(fileURLWithPath: "image.jpg")
            let suffix = url.path.components(separatedBy: ".").last ?? ""
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
