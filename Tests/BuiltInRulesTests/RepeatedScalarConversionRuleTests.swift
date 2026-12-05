@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RepeatedScalarConversionRuleTests {
    @Test
    func resolvesTheInnerInitializerAndPreservesTheOuterContext() throws {
        let config = try #require(makeConfig(nil, RepeatedScalarConversionRule.identifier))
        let file = Example(code: """
            typealias Count = Int
            func process(_ i: Int, _ b: UInt8, _ d: Double, _ s: String) {
                let widened = Int(Int(b))
                let rounded = Count(Int(d))
                let texts = String(String(s))
                let differs = Int(UInt16(b))
                let parsed = Int(String(s))
                let direct = Int(i)
                print(widened, rounded, texts, differs, parsed as Any, direct)
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.compactMap(\.location.line) == [3, 4, 5])
    }
}
