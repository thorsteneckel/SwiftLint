@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateSetLiteralElementRuleTests {
    @Test
    func resolvesAliasesAndComparesLiteralValues() throws {
        let config = try #require(makeConfig(nil, DuplicateSetLiteralElementRule.identifier))
        let file = Example(code: #"""
            struct Set<Element>: ExpressibleByArrayLiteral { init(arrayLiteral elements: Element...) {} }
            typealias Letters = Swift.Set<Character>
            let letters: Letters = ["é", "e\u{301}", "x"]
            let custom: Set<Int> = [1, 1]
            let list = [1, 1]
            let numbers: Swift.Set<Int> = [2, 0x02, 0b10]
            let mixed: [Swift.Set<Int>] = [[3, 3], [3, 4]]
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 6, 6, 7])
    }
}
