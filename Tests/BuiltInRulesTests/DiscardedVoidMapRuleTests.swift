import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DiscardedVoidMapRuleTests {
    @Test
    func checksTheResolvedMapAndUseOfItsResult() throws {
        let config = try #require(makeConfig(["severity": "error"], "discarded_void_map"))
        let source = #"""
            struct Custom {
                func map(_ transform: (Int) -> Void) -> [Void] { [transform(1)] }
            }
            extension Array where Element == String {
                func map(_ transform: (String) -> Void) -> [Void] { [transform("")] }
            }
            func log(_ number: Int) { print(number) }
            func use(_ numbers: [Int], custom: Custom) {
                _ = numbers.map(log)
                let _ = numbers.map { number in log(number) }
                numbers.map { log($0) }
                let _: [Void] = numbers.map(log)
                _ = numbers.map { $0 + 1 }
                _ = numbers.lazy.map(log)
                _ = custom.map(log)
                _ = ["value"].map { print($0) }
                let retained = numbers.map(log)
                print(retained.count)
            }
            func returning(_ numbers: [Int]) -> [Void] { numbers.map(log) }
            func logThrowing(_ number: Int) throws { print(number) }
            func throwing(_ numbers: [Int]) throws {
                _ = try (numbers.map(logThrowing))
                print("🌱"); numbers.map(log)
            }
            typealias Empty = Void
            func effect(_ number: Int) -> Empty { print(number) }
            func useAlias() { _ = [1].map(effect) }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [9, 10, 11, 23, 24, 28])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func leavesResultBuilderExpressionsAlone() throws {
        let config = try #require(makeConfig(nil, "discarded_void_map"))
        let source = #"""
            @resultBuilder enum Batch {
                static func buildBlock(_ components: [Void]...) -> Int { components.count }
            }
            @Batch func use() -> Int {
                [1].map { print($0) }
                [2].map { print($0) }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
