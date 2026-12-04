@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ShadowedStandardLibraryNameRuleTests {
    @Test
    func resolvesProtectedStandardTypesAndGlobalFunctions() throws {
        let names = [
            "Swift.String": "Client code uses native text",
            "Swift.print": "Clients use the standard output function",
            "Swift.FixtureOnly": "Only present in this module",
            "Swift.min": "Minimum of two Comparable values",
        ]
        let config = try #require(makeConfig(["names": names], ShadowedStandardLibraryNameRule.identifier))
        let file = Example(code: """
            public struct String {}
            public let print = 42
            public struct FixtureOnly {}
            public func min(_ value: Int) -> Int { value }
            public struct Container { public struct String {} }
            func work(String: Int) { let print = String; Swift.print(print) }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [1, 2])
        #expect(findings.first?.reason.contains("Client code uses native text") == true)
        #expect(findings.last?.reason.contains("Swift.print") == true)
    }

    @Test
    func excludesInternalOrSPIExportsAndForwardingAliases() throws {
        let names = ["Swift.Array": "Collection spelling", "Swift.Set": "Set spelling", "Swift.String": "Native text"]
        let config = try #require(makeConfig(["names": names], ShadowedStandardLibraryNameRule.identifier))
        let file = Example(code: """
            @_spi(Testing) public enum Array {}
            public typealias Set<Element: Swift.Hashable> = Swift.Set<Element>
            enum String {}
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
