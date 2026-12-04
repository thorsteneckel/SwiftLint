@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantDecimalLiteralConversionTests {
    @Test
    func preservesIntegerRangeAndParseFailures() throws {
        let config = try #require(makeConfig(nil, RedundantDecimalLiteralConversionRule.identifier))
        let example = Example(code: """
            import Foundation
            func review(_ units: UInt16) {
                _ = Foundation.Decimal(UInt8(0xff))
                _ = Decimal(Int16(-0x80))
                _ = Decimal(UInt64(4_000_000_000))
                _ = Decimal(Double(0.15))
                _ = Decimal(units)
                _ = Decimal(string: String("invalid"), locale: Locale(identifier: "en_US_POSIX"))
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4, 8])
    }

    @Test
    func keepsShadowedConversions() throws {
        let config = try #require(makeConfig(nil, RedundantDecimalLiteralConversionRule.identifier))
        let example = Example(code: """
            import Foundation
            func read(_ Int8: (Swift.Int8) -> Swift.Int8, _ String: (Swift.String) -> Swift.String) {
                _ = Decimal(Int8(12))
                _ = Decimal(string: String("0.5"))
            }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func keepsCustomFoundationOverloads() throws {
        let config = try #require(makeConfig(nil, RedundantDecimalLiteralConversionRule.identifier))
        let example = Example(code: """
            import Foundation
            extension Decimal { init(_ custom: Int8) { self = 88 } }
            func make() { _ = Decimal(Int8(12)) }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
