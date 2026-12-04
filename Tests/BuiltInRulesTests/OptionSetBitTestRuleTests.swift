@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OptionSetBitTestRuleTests {
    @Test
    func distinguishesMembershipFromNonemptyIntersection() throws {
        let config = try #require(makeConfig(nil, OptionSetBitTestRule.identifier))
        let file = Example(code: """
            private struct Flags: OptionSet {
                let rawValue: UInt
                static let one = Self(rawValue: 1)
                static let both = Self(rawValue: 3)
                static let empty = Self(rawValue: 0)
            }
            private func test(_ value: Flags) -> [Bool] {
                [(value.rawValue & Flags.one.rawValue) != 0,
                 (value.rawValue & Flags.one.rawValue) == 0,
                 (value.rawValue & Flags.both.rawValue) != 0,
                 (value.rawValue & Flags.both.rawValue) == 0,
                 (value.rawValue & Flags.both.rawValue) == Flags.both.rawValue,
                 (value.rawValue & Flags.both.rawValue) != Flags.both.rawValue,
                 (value.rawValue & Flags.empty.rawValue) != 0]
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.map(\.reason) == [
            "Express this bit test as 'value.contains(Flags.one)'",
            "Express this bit test as '!value.contains(Flags.one)'",
            "Express this bit test as '!value.intersection(Flags.both).isEmpty'",
            "Express this bit test as 'value.intersection(Flags.both).isEmpty'",
            "Express this bit test as 'value.contains(Flags.both)'",
            "Express this bit test as '!value.contains(Flags.both)'",
        ])
    }

    #if os(macOS)
    @Test
    func preservesWritingOptionProtectionModes() throws {
        let config = try #require(makeConfig(nil, OptionSetBitTestRule.identifier))
        let file = Example(code: """
            import Foundation
            func check(_ value: Data.WritingOptions, _ mask: Data.WritingOptions) -> [Bool] {
                [(value.rawValue & Data.WritingOptions.atomic.rawValue) != 0,
                 (value.rawValue & mask.rawValue) == mask.rawValue,
                 (value.rawValue & mask.rawValue) != 0]
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.map(\.reason) == ["Express this bit test as 'value.contains(Data.WritingOptions.atomic)'"])
    }
    #endif
}
