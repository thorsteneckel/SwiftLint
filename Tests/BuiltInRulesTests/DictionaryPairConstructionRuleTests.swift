import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DictionaryPairConstructionRuleTests {
    @Test
    func keepsTheLastValueForAnUnprovenOrRepeatedKey() throws {
        let config = try #require(makeConfig(nil, DictionaryPairConstructionRule.identifier))
        let file = Example(code: """
            func f(_ key: Int) -> Int? {
                let table = [(1, 5), (1, 9)].reduce(into: [:]) { $0[$1.0] = $1.1 }
                return table[key]
            }
            """)
        let result = violations(file, config: config, requiresFileOnDisk: true)
        let reason = "Use Dictionary(_:uniquingKeysWith:) and keep the last value for duplicate keys"
        #expect(result.map(\.reason) == [reason])
    }

    @Test
    func keepsTheExistingCombinerWhenThePairMapIsAnIdentity() throws {
        let config = try #require(makeConfig(nil, DictionaryPairConstructionRule.identifier))
        let file = Example(code: """
            func f(_ pairs: [(Int, Int)], _ key: Int) -> Int? {
                Dictionary(pairs.map { ($0.0, $0.1) }, uniquingKeysWith: -)[key]
            }
            """)
        let swapped = file.with(code: file.code.replacingOccurrences(of: "($0.0, $0.1)", with: "($0.1, $0.0)"))
        let result = violations(file, config: config, requiresFileOnDisk: true)
        #expect(result.map(\.reason) == ["Pass the original pairs to the dictionary initializer"])
        #expect(violations(swapped, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
