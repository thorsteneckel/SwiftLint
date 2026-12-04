@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnderlyingErrorKeyLiteralRuleTests {
    @Test(arguments: [
        (#""context": "Store""#, 1),
        ("NSUnderlyingErrorKey: cause", 0),
    ])
    func preservesAnExistingCause(additionalEntry: String, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, UnderlyingErrorKeyLiteralRule.identifier))
        let file = Example(code: """
            import Foundation
            func work() throws {}
            public func load() throws {
                do { try work() } catch let cause {
                    throw NSError(domain: "Store", code: 4, userInfo: [
                        "NSUnderlyingErrorKey": cause as NSError, \(additionalEntry),
                    ])
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
