@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FreshLockForSharedStateRuleTests {
    @Test(arguments: [(1, 0), (2, 1)])
    func checksWhetherARecursiveLockCanBeSharedAcrossIterations(iterations: Int, expectedCount: Int) throws {
        let config = try #require(makeConfig(nil, FreshLockForSharedStateRule.identifier))
        let file = Example(code: """
            import Dispatch
            import Foundation
            final class Counter: @unchecked Sendable { var value = 0 }
            func add(_ counter: Counter) {
                DispatchQueue.concurrentPerform(iterations: \(iterations)) { _ in
                    let lock = NSRecursiveLock()
                    lock.withLock { counter.value += 1 }
                }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).count == expectedCount)
    }
}
