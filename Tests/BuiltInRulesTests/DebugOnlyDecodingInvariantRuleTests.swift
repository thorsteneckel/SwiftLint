@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DebugOnlyDecodingInvariantRuleTests {
    @Test
    func keepsIndependentDebugConditions() throws {
        let config = try #require(makeConfig(nil, DebugOnlyDecodingInvariantRule.identifier))
        let file = Example(code: """
            public struct Count: RawRepresentable, Decodable {
                public let rawValue: Int
                public init?(rawValue: Int) {
                    guard rawValue >= 0 else { return nil }
                    self.rawValue = rawValue
                }
                public init(from decoder: any Decoder) throws {
                    let value = try decoder.singleValueContainer().decode(Int.self)
                    assert(value < 500)
                    self.rawValue = value
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
