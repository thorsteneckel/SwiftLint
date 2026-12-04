@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PublicAPIEdgeUnderscoreRuleTests {
    @Test
    func distinguishesRootRequirementsAndMembers() throws {
        let config = try #require(makeConfig(nil, PublicAPIEdgeUnderscoreRule.identifier))
        let file = Example(code: """
            public protocol API { func _run() }
            public struct Client: API { public func _run() {} }
            public func make_() {}
            func _internal() {}
            @_spi(Testing) public func _testHook() {}
            public protocol Extended: API { func _extra() }
            public enum _State { case ready }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [1, 3, 7])
    }
}
