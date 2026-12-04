@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ScalarIdentityConversionRuleTests {
    @Test
    func limitsSuggestionsToVerifiedValuePreservingInitializers() throws {
        let config = try #require(makeConfig(nil, ScalarIdentityConversionRule.identifier))
        let file = Example(code: """
            typealias Tiny = UInt8
            func f(_ n: Int, _ b: Tiny, _ s: String, _ d: Double) {
                let a = Int(n)
                let small = Tiny(b)
                let text = String(s)
                let other = Int(b)
                let rounded = Int(d)
                let parsed = Int(s)
                print(a, small, text, other, rounded, parsed as Any)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3, 4, 5])
    }
}
