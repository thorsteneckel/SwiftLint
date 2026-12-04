@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DeeplyImmutableConstantRuleTests {
    @Test
    func checksOnlySelectedSymbolsAndFollowsPublicStoredReferences() throws {
        let rule = DeeplyImmutableConstantRule.identifier
        let config = try #require(makeConfig(["symbols": ["Defaults.selected"]], rule))
        let file = Example(code: """
            public final class Leaf: @unchecked Sendable { public var limit = 1 }
            public final class Options: Sendable { public let leaf = Leaf() }
            public enum Defaults {
                public static let selected = Options()
                public static let other = Options()
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.map(\.location.line) == [4])
    }
}
