@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectObjectIdentityRuleTests {
    @Test
    func distinguishesObjectLifetimesAndSelectedOverloads() throws {
        let config = try #require(makeConfig(nil, DirectObjectIdentityRule.identifier))
        let file = Example(code: """
            final class Box {}
            extension Swift.ObjectIdentifier { init(_ box: Box) { self.init(Box.self) } }
            func equal(_ left: AnyObject, _ right: AnyObject, box: Box) -> Bool {
                let other = right
                _ = ObjectIdentifier(left) != Swift.ObjectIdentifier(other)
                _ = ObjectIdentifier(box) == ObjectIdentifier(box)
                _ = ObjectIdentifier(Box.self) == ObjectIdentifier(Box.self)
                return ObjectIdentifier(Box()) == ObjectIdentifier(Box())
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5])
    }

    @Test
    func checksAnIndependentlyOverloadedIdentityOperator() throws {
        let config = try #require(makeConfig(nil, DirectObjectIdentityRule.identifier))
        let file = Example(code: """
            final class Box {}
            func === (left: Box, right: Box) -> Bool { false }
            func review(_ left: Box, _ right: Box) {
                _ = ObjectIdentifier(left) == ObjectIdentifier(right)
                _ = ObjectIdentifier(left) != ObjectIdentifier(right)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5])
    }
}
