@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FunctorCallStyleRuleTests {
    @Test
    func distinguishesTheCallableOverloadsFromMethodReferencesAndClosures() throws {
        let file = Example(code: """
            struct F {
                func callAsFunction(_ value: Int) -> Int { value }
                func callAsFunction(_ value: String) -> String { value }
            }
            func use(_ value: F, _ closure: (Int) -> Int) {
                let first = value.callAsFunction(1)
                let second = value("text")
                let ref: (Int) -> Int = value.callAsFunction
                print(first, second, ref(2), closure(3))
            }
            """)
        let implicit = try #require(makeConfig(nil, FunctorCallStyleRule.identifier))
        let explicit = try #require(makeConfig(["prefer_explicit": true], FunctorCallStyleRule.identifier))
        let implicitFindings = violations(file, config: implicit, requiresFileOnDisk: true)
        let explicitFindings = violations(file, config: explicit, requiresFileOnDisk: true)
        #expect(implicitFindings.compactMap(\.location.line) == [6])
        #expect(explicitFindings.compactMap(\.location.line) == [7])
    }
}
