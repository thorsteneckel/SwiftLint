@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyDequeInitializerRuleTests {
    @Test
    func resolvesCollectionAndEmptyConstructors() throws {
        let config = try #require(makeConfig(nil, EmptyDequeInitializerRule.identifier))
        let file = Example(code: """
            import Collections
            func empty() -> Deque<Int?> {
                let queue = DequeModule.Deque<[Int]>([])
                let inferred: Deque<String> = .init([])
                let nonempty = Deque<Int>([1])
                let documented = Deque<Int>([/* kept */])
                print(queue, inferred, nonempty, documented)
                return Deque<Int?>.init([])
            }
            """)
        let found = violations(file, config: config, requiresFileOnDisk: true)
        #expect(found.compactMap(\.location.line) == [3, 4, 8])
    }

    @Test
    func preservesMoreSpecificOverloads() throws {
        let config = try #require(makeConfig(nil, EmptyDequeInitializerRule.identifier))
        let file = Example(code: """
            import DequeModule
            extension Deque where Element == Int {
                init(_ values: [Int]) { self.init() }
            }
            extension Deque where Element == String {
                init() { self.init(["custom"]) }
            }
            let numbers = Deque<Int>([])
            let strings = Deque<String>([])
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }
}
