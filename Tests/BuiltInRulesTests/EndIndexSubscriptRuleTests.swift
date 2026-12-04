import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EndIndexSubscriptRuleTests {
    @Test
    func resolvesCollectionRequirementsWithoutAssumingAnIntegerIndex() throws {
        let config = try #require(makeConfig(["severity": "error"], "end_index_subscript"))
        let source = """
            func f<C: Collection>(_ c: C, _ a: ArraySlice<Int>, _ s: String,
                                  _ members: Set<String>, _ d: [String: Int]) {
                _ = c[c.endIndex]
                _ = a[a.endIndex]
                _ = s[s.endIndex]
                _ = members[members.endIndex]
                let first = d.endIndex, last = first
                _ = d[last]
                _ = a[a.startIndex..<a.endIndex]
            }
            """
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [3, 4, 5, 6, 8])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func separatesOtherCollectionsCustomMembersAndChangedEnds() throws {
        let config = try #require(makeConfig(nil, "end_index_subscript"))
        let source = """
            struct Store {
                var endIndex: Int { 0 }
                subscript(_ key: Int) -> Int { key }
            }
            func f<C: Collection>(_ a: [Int], _ b: [Int], _ x: Store, _ c: C) {
                _ = a[b.endIndex]
                _ = x[x.endIndex]
                var changed = a
                let old = changed.endIndex
                changed.append(1)
                _ = changed[old]
                let previous = c.endIndex
                _ = c[previous]
                let finish = a.endIndex
                do { let a = b; _ = a[finish] }
            }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomOverloads() throws {
        let config = try #require(makeConfig(nil, "end_index_subscript"))
        let source = """
            extension Array where Element == Int { var endIndex: Int { startIndex } }
            extension Array where Element == String { subscript(_ index: Int) -> String { "" } }
            func f(_ a: [Int], _ b: [String]) { _ = a[a.endIndex]; _ = b[b.endIndex] }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
