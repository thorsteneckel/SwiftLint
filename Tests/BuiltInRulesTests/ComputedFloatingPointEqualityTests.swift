@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ComputedFloatingPointEqualityTests {
    @Test
    func keepsSentinelsAndIdenticalExpressions() throws {
        let config = try #require(makeConfig(nil, ComputedFloatingPointEqualityRule.identifier))
        let example = Example(code: """
            typealias Quantity = Double
            func compare(_ x: Quantity, _ y: Quantity) {
                _ = (x + y) == (x * 2)
                _ = (x + y) != (x + y)
                _ = (x + y) == .infinity
                _ = x / y == 0.5
            }
            func integers(_ i: Int, _ j: Int) -> Bool { i + j == i * 2 }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3])
    }

    @Test
    func permitsAnExplicitFractionalExpectationProfile() throws {
        let config = try #require(makeConfig(
            ["check_fractional_literals": true], ComputedFloatingPointEqualityRule.identifier
        ))
        let example = Example(code: """
            func compare(_ x: Float, _ y: Float) {
                _ = x + y != 0.3
                _ = -0.5 == (x / y)
                _ = x * y == 0.0
                _ = x * y == 1.0
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2, 3])
    }

    @Test
    func respectsCustomOperators() throws {
        let config = try #require(makeConfig(nil, ComputedFloatingPointEqualityRule.identifier))
        let example = Example(code: """
            func == (left: Double, right: Double) -> String { "custom" }
            func check(_ x: Double, _ y: Double) -> String { x / y == x - y }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
