@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct CombinedIntegerExtremaRuleTests {
    @Test
    func preservesBindingOrderEmptyArraysAndEquivalentExtrema() throws {
        let config = try #require(makeConfig(nil, CombinedIntegerExtremaRule.identifier))
        let file = Example(code: """
            import Algorithms
            func extrema(_ a: [UInt8], _ b: [UInt8], _ s: [String]) {
                if let hi = a.max(), let lo = a.min() { print(lo, hi) }
                if let lo = a.min(), let hi = b.max() { print(lo, hi) }
                if let lo = s.min(), let hi = s.max() { print(lo.utf8, hi.utf8) }
                guard let lo = a.min(), let hi = a.max() else { return }
                print(lo, hi)
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.compactMap(\.location.line) == [3, 6])
    }
}
