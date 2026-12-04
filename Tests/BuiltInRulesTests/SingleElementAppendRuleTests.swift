@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleElementAppendRuleTests {
    @Test
    func resolvesBothAppendsAndPreservesTheElementRange() throws {
        let config = try #require(makeConfig(nil, SingleElementAppendRule.identifier))
        let file = Example(code: """
            extension Array where Element == Int { mutating func append(_ item: Int) { self = [] } }
            func add(_ numbers: inout [Int], _ items: inout [String], _ slices: inout ArraySlice<String>) {
                numbers.append(contentsOf: [1])
                items.append(contentsOf: [/* é */ "value",])
                slices.append(contentsOf: ["value"])
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4])
    }
}
