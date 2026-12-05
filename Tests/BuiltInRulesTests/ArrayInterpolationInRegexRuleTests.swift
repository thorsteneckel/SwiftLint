@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ArrayInterpolationInRegexRuleTests {
    @Test
    func findsArraysInCompilerResolvedPatternsAndConstants() throws {
        let config = try #require(makeConfig(nil, ArrayInterpolationInRegexRule.identifier))
        let file = Example(code: #"""
            import Foundation
            func review(_ words: [String], _ counts: [Int]) throws {
                let pattern = "^\(words)$", alias = pattern
                _ = try Regex(alias)
                _ = try NSRegularExpression(pattern: alias)
                _ = try Regex("\(counts)\(words)")
                _ = try NSRegularExpression(pattern: "\(["a.", "b|c"])", options: [])
                _ = try NSRegularExpression(pattern: "\(words)", options: .ignoreMetacharacters)
                print("debug \(words)")
                _ = try Regex(words.joined(separator: "|"))
                _ = try Regex("\(String(describing: words))")
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 6, 6, 7])
    }

    @Test
    func preservesCustomInterpolationAndPatternFragments() throws {
        let config = try #require(makeConfig(nil, ArrayInterpolationInRegexRule.identifier))
        let file = Example(code: #"""
            extension DefaultStringInterpolation {
                mutating func appendInterpolation(_ words: [String]) { appendLiteral(words.joined()) }
            }
            func review(_ words: [String], _ regexes: [Regex<AnyRegexOutput>]) throws {
                _ = try Regex("\(words)")
                _ = try Regex("\(regexes)")
            }
            """#)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
