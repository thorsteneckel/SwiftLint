import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RegexCaptureIndexRuleTests {
    @Test
    func checksKnownFirstMatchOrigins() throws {
        let config = try #require(makeConfig(nil, "regex_capture_index"))
        let source = #"""
            func inspect() throws {
                let regex = try Foundation.NSRegularExpression(pattern: "(a)?(?:b)")
                guard let match = regex.firstMatch(in: text, options: [], range: range) else { return }
                let alias = match
                _ = alias.range(at: 0)
                _ = alias.range(at: 1)
                _ = alias.range(at: 0b10)
                _ = alias.range(at: -1)
                _ = alias.range(at: index)
                var mutable = match
                _ = mutable.range(at: 3)
                _ = (try NSRegularExpression(pattern: "[(]")).firstMatch(in: text, range: range)?.range(at: 1)
                _ = (try NSRegularExpression(pattern: pattern)).firstMatch(in: text, range: range)?.range(at: 7)
            }
            """#
        #expect(violations(Example(code: source), config: config).compactMap(\.location.line).sorted() == [7, 8, 12])
    }
}
