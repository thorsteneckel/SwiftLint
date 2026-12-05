import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ReuseIterationElementRuleTests {
    @Test
    func resolvesCollectionKeyAndReplacementWithoutUnwrappingAStoredNil() throws {
        let config = try #require(makeConfig(["severity": "error"], "reuse_iteration_element"))
        let code = """
            typealias Values = [Int?]
            func f(_ a: Values, _ d: [String: Int?]) {
                for (i, _) in a.enumerated() { let x = a[i]; print(x as Any) }
                for (key, élément) in d { let x = d[key]!; print(x as Any, élément as Any) }
                for (key, _) in d { let x = d[key]; print(x as Any) }
            }
            func first(_ a: Values) -> Int? {
                for (i, value) in a.enumerated() { return a[i] }
                return nil
            }
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [3, 4, 8])
        #expect(findings.allSatisfy { $0.severity == .error })
        #expect(findings.contains { $0.reason.contains("élément") })
    }

    @Test
    func skipsSlicesMutationsChangedBindingsAndDeferredReads() throws {
        let config = try #require(makeConfig(nil, "reuse_iteration_element"))
        let code = """
            func f(_ s: ArraySlice<Int>, _ a: [Int], _ d: [Double: Int], other: [Int]) {
                for (i, _) in s.enumerated() { let x = s[i]; print(x) }
                for (i, value) in a.enumerated() { let value = 42; let x = a[i]; print(x, value) }
                for (i, _) in a.enumerated() { let i = 0; let x = a[i]; print(x) }
                for (i, _) in a.enumerated() { let a = other; let x = a[i]; print(x) }
                for (i, _) in a.enumerated() { let x = { a[i] }; print(x()) }
                for (k, _) in d { let x = d[k]!; print(x) }
                let complex = [(value: 1, code: 2)]
                for (i, _) in complex.enumerated() { let x = complex[i]; print(x) }
                var changed = a
                for (i, _) in changed.enumerated() { changed[i] += 1; let x = changed[i]; print(x) }
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func checksTheSelectedEnumeratedAndSubscriptImplementations() throws {
        let config = try #require(makeConfig(nil, "reuse_iteration_element"))
        let code = """
            extension Array where Element == Int {
                func enumerated() -> [(Int, Int)] { [(0, 0)] }
            }
            extension Dictionary where Key == String, Value == Int {
                subscript(_ key: String) -> Int? { 0 }
            }
            func f(_ a: [Int], _ d: [String: Int]) {
                for (i, _) in a.enumerated() { let x = a[i]; print(x) }
                for (k, _) in d { let x = d[k]!; print(x) }
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
