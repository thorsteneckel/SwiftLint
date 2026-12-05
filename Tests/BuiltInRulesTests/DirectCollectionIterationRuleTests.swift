@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectCollectionIterationRuleTests {
    @Test
    func preservesSnapshotsAndRecognizesIntegerRanges() throws {
        let config = try #require(makeConfig(nil, DirectCollectionIterationRule.identifier))
        let file = Example(code: """
            func inspect(_ original: [Int], _ mutable: inout [Int]) {
                let frozen = original
                for item in Array(frozen) { print(item) }
                for item in Array(mutable) { mutable.append(item) }
                for item in Swift.Array(2...5) { print(item) }
                for character in Array("abc") { print(character) }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 5])
    }

    @Test
    func preservesDynamicMetatypeEvaluation() throws {
        let config = try #require(makeConfig(nil, DirectCollectionIterationRule.identifier))
        let file = Example(code: """
            func factory() -> [Int].Type { print("look up"); return [Int].self }
            func inspect(_ original: [Int]) {
                for item in Array<Int>.init(original) { print(item) }
                for item in [Int].init(original) { print(item) }
                for item in factory().init(original) { print(item) }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }
}
