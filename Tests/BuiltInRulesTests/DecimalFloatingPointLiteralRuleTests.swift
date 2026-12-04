@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DecimalFloatingPointLiteralRuleTests {
    @Test
    func distinguishesTypedLiteralsFromRealDoubleInputs() throws {
        let config = try #require(makeConfig(nil, DecimalFloatingPointLiteralRule.identifier))
        let example = Example(code: """
            import Foundation
            typealias Amount = Decimal
            func review(_ measured: Double) {
                _ = Amount(0x1p-1)
                let _: Amount = -0.1234567890123456789
                _ = Decimal(floatLiteral: 1e-2)
                let _: Amount = .init((0.55))
                _ = Decimal(measured)
                _ = Decimal(2)
                _ = Decimal(string: "12.5")
            }
            """)
        let findings = violations(example, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5, 6, 7])
    }

    @Test
    func excludesUnrelatedTypesAndProjectInitializers() throws {
        let config = try #require(makeConfig(nil, DecimalFloatingPointLiteralRule.identifier))
        let example = Example(code: """
            import Foundation
            struct Other { init(_ value: Double) {} }
            extension Decimal { init(measurement: Double) { self.init(measurement) } }
            func make() { _ = Other(0.1); _ = Decimal(measurement: 0.2) }
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
