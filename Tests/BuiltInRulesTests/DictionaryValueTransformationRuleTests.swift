@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DictionaryValueTransformationRuleTests {
    @Test
    func keepsKeyIdentityAndObservableIterationOrder() throws {
        let config = try #require(makeConfig(nil, DictionaryValueTransformationRule.identifier))
        let file = Example(code: """
            func f(_ words: [Int: String], n: Int) -> String? {
                let transformed = Dictionary(uniqueKeysWithValues: words.map { k, v in (k, v.uppercased()) })
                let ordered = Dictionary(uniqueKeysWithValues: words.map { ($0.key, $0.value.lowercased()) })
                print(ordered.keys)
                return transformed[n]
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2])
    }
}
