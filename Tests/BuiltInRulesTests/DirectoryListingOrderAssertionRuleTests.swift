@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectoryListingOrderAssertionRuleTests {
    @Test(arguments: [
        (#"["one"]"#, 0),
        (#"["one", "two"]"#, 1),
    ])
    func followsImmutableAliasesInAReversedComparison(names: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, DirectoryListingOrderAssertionRule.identifier))
        let file = Example(code: """
            import Foundation
            import Testing
            func check(_ directory: String) throws {
                let manager = FileManager.default
                let actual = try manager.contentsOfDirectory(atPath: directory)
                let expected = \(names)
                try #require(expected == actual)
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
