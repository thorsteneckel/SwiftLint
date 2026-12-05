@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ContextualCollectionLiteralRuleTests {
    @Test
    func preservesUniqueKeysAndCollectionInference() throws {
        let config = try #require(makeConfig(nil, ContextualCollectionLiteralRule.identifier))
        let file = Example(code: #"""
            func f(_ value: Int) {
                let numbers: Set<Int> = Swift.Set([1, value])
                let names: [String: Int] = Dictionary(uniqueKeysWithValues: [("a", value), ("b", 2)])
                let empty: [Int: Int] = Dictionary(uniqueKeysWithValues: [])
                let duplicate: [Int: Int] = Dictionary(uniqueKeysWithValues: [(0x10, 1), (16, 2)])
                let def = Set([1, 2])
                let conflict: [Int: Int] = Dictionary([(1, 2), (1, 3)], uniquingKeysWith: +)
                print(numbers, names, empty, duplicate, def, conflict)
            }
            """#)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3, 4])
    }
}
