@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantModuleQualifierRuleTests {
    @Test
    func distinguishesEquivalentTypesAndOverloadsFromShadowing() throws {
        let config = try #require(makeConfig(nil, RedundantModuleQualifierRule.identifier))
        let file = Example(code: """
            struct Store {
                struct Int {}
                let external: Swift.Int
                let value: Swift.String
            }
            func evaluate(_ a: Int, _ b: Int) -> Int { Swift.max(a, b) }
            func shadow(_ a: Int, _ b: Int) -> Int {
                func max(_ x: Int, _ y: Int) -> Int { 0 }
                return Swift.max(a, b)
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 6])
    }

    @Test
    func preservesAdjacentCommentsButChecksSeparatedUnicodeTrivia() throws {
        let config = try #require(makeConfig(nil, RedundantModuleQualifierRule.identifier))
        let comment = "/* 👨‍👩‍👧‍👦 */"
        let source = "let count: Swift.Int = 1"
        let adjacent = Example(code: comment + "\n" + source)
        #expect(violations(adjacent, config: config, requiresFileOnDisk: true).isEmpty)
        let separated = Example(code: comment + "\n\n" + source)
        #expect(violations(separated, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [3])
    }

    @Test
    func respectsExplicitOriginsAndProjectModules() throws {
        let config = try #require(makeConfig(
            ["modules": ["Foundation", "Swift"], "excluded_symbols": ["Swift.Int"]],
            RedundantModuleQualifierRule.identifier
        ))
        let file = Example(code: """
            import Foundation
            let count: Swift.Int = 1
            let date: Foundation.Date? = nil
            let example: Foundation.Date? = nil // The Foundation type is part of this example.
            // Keep the module visible.
            let type: Swift.String = ""
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [3])
    }
}
