@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RepeatedArrayMembershipRuleTests {
    @Test
    func checksAllAccessesToTheSamePrivateConstant() throws {
        let config = try #require(makeConfig(["minimum_elements": 3, "minimum_uses": 2],
                                             RepeatedArrayMembershipRule.identifier))
        let file = Example(code: """
            enum Routes {
                private static let routes = ["id", "ß", "🇫🇷"]
                private static let ordered = ["a", "b", "c"]
                static func valid(_ key: String) -> Bool { routes.contains(key) || Self.routes.contains("é") }
                static func other(_ key: String) -> Bool {
                    ordered.contains(key) || ordered.contains("a") || ordered.first == key
                }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2])
        #expect(findings.first?.reason.contains("2 membership call sites") == true)
    }

    @Test
    func preservesCustomSetSearchAndConditionallyCompiledConsumers() throws {
        let config = try #require(makeConfig(nil, RepeatedArrayMembershipRule.identifier))
        let file = Example(code: """
            extension Set where Element == Int { func contains(_ n: Int) -> Bool { false } }
            private let numbers = [1, 2, 3, 4, 5, 6, 7, 8]
            private let names = ["one", "two", "three", "four", "five", "six", "seven", "eight"]
            func valid(_ n: Int) -> Bool { numbers.contains(n) || numbers.contains(1) || numbers.contains(2) }
            func valid(_ s: String) -> Bool { names.contains(s) || names.contains("a") || names.contains("b") }
            #if LEGACY
            func orderedNames() -> [String] { names }
            #endif
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func standardHashingPreservesMembershipAcrossNormalizationAndDuplicates() {
        let values = ["é", "e\u{301}", "🇫🇷", "ß", "a", "", "a", "z"]
        let set = Set(values)
        for key in values + ["ss", "É", "🇫", "e", "A"] {
            #expect(values.contains(key) == set.contains(key))
        }
    }
}
