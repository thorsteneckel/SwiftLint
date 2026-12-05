@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SelfRetainingMethodCacheRuleTests {
    @Test
    func namesBothEndsOfTheOwnershipCycle() throws {
        let config = try #require(makeConfig(nil, SelfRetainingMethodCacheRule.identifier))
        let file = Example(code: """
            final class Worker {
                private var tasks: [String: () -> Int] = [:]
                func start() { tasks["job"] = { [self] in self.answer() } }
                private func answer() -> Int { 42 }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.map(\.reason) == ["'self.tasks' retains 'answer', which retains this 'Worker'"])
    }
}
