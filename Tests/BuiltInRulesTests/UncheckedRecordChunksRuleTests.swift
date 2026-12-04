@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UncheckedRecordChunksRuleTests {
    @Test(arguments: [("Precondition", 1), ("Note", 0)])
    func requiresTheDocumentedWidth(callout: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, UncheckedRecordChunksRule.identifier))
        let file = Example(code: """
            /// - \(callout): words.count % 3 == 0.
            public func records(_ words: [Int]) -> [ArraySlice<Int>] {
                stride(from: 0, to: words.count, by: 3).map { start in words.dropFirst(start).prefix(3) }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
