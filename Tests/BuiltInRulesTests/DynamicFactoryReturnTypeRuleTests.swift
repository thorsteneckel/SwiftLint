@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DynamicFactoryReturnTypeRuleTests {
    @Test
    func verifiesBothSubclassCallsAfterChangingTheFactorySignature() throws {
        let config = try #require(makeConfig(nil, DynamicFactoryReturnTypeRule.identifier))
        let file = Example(code: """
            fileprivate class Item {
                required init(count: Int) {}
                final class func create(_ count: Int) -> Item { return self.init(count: count) }
            }
            private final class Small: Item {}
            private final class Large: Item {}
            private func small() -> Small { Small.create(1) as! Small }
            private func large() -> Large { Large.create(9) as! Large }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == 1)
    }
}
