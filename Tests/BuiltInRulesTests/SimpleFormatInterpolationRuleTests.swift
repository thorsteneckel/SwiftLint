@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SimpleFormatInterpolationRuleTests {
    @Test
    func preservesWidthLocaleAndArgumentType() throws {
        let config = try #require(makeConfig(nil, SimpleFormatInterpolationRule.identifier))
        let file = Example(code: """
            import Foundation
            func f(_ n: Int32, large: Int64, word: String) {
                let plain = String(format: "n=%d%%", n)
                let object = String(format: "word=%@", word)
                let width = String(format: "%04d", n)
                let wide = String(format: "%d", large)
                let locale = String(format: "%d", locale: Locale.current, n)
                print(plain, object, width, wide, locale)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4])
    }
}
