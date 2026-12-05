import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StaticStringSplitRuleTests {
    @Test
    func preservesEachLiteralElementAndTheSelectedSplitOptions() throws {
        let config = try #require(makeConfig(["severity": "error"], "static_string_split"))
        let source = #"""
            import Foundation
            let foundation = "a//b/".components(separatedBy: "/")
            let limit = ",a,,b,".split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let omitted = ",a,,b,".split(separator: ",").map(Swift.String.init)
            let several = "a--b----".split(separator: "--", omittingEmptySubsequences: false).map(String.init)
            let whitespace = " α \t β ".split(whereSeparator: \.isWhitespace).map(String.init)
            let noSplit = "a/b".split(separator: "/", maxSplits: 0).map(String.init)
            let empty: [String] = "".split(separator: ",").map(String.init)
            let escaped = "a\"#b\\c".components(separatedBy: "#")
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        let expected = [
            #"["a", "", "b", ""]"#,
            #"["", "a,,b,"]"#,
            #"["a", "b"]"#,
            #"["a", "b", "", ""]"#,
            #"["α", "β"]"#,
            #"["a/b"]"#,
            "[]",
            #"["a\"", "b\\c"]"#,
        ]
        #expect(results.compactMap(\.location.line) == Array(2...9))
        #expect(results.map(\.reason) == expected.map { "Replace this static split with \($0)" })
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesSlicesAndDynamicOrCustomCalls() throws {
        let config = try #require(makeConfig(nil, "static_string_split"))
        let source = #"""
            import Foundation
            func examine(_ limit: Int, _ separator: String, _ flag: Bool) {
                _ = " a b".split(separator: " ").last?.base
                _ = " a b".split(separator: " ").last?.startIndex
                _ = "a/b".split(separator: "/", maxSplits: limit).map(String.init)
                _ = "a/b".split(separator: "/", omittingEmptySubsequences: flag).map(String.init)
                _ = "a/b".components(separatedBy: separator)
                _ = "a/b".components(separatedBy: CharacterSet.whitespaces)
                _ = "a/b".split(whereSeparator: { _ in flag }).map(String.init)
                _ = "a/b".split(separator: "/").map { $0.uppercased() }
                _ = "".split(separator: ",").map(String.init)
                _ = "\(separator)/b".components(separatedBy: "/")
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func respectsOverloadsOnStandardLibraryTypes() throws {
        let config = try #require(makeConfig(nil, "static_string_split"))
        let source = #"""
            import Foundation
            extension String {
                func components(separatedBy value: String) -> [String] { [self] }
            }
            extension Array where Element == Substring {
                func map(_ transform: (Substring) -> String) -> [String] { [] }
            }
            let a = "a/b".components(separatedBy: "/")
            let b = "a/b".split(separator: "/").map(String.init)
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
