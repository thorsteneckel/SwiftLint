import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantRemovalCheckRuleTests {
    @Test
    func resolvesSetAndDictionaryMembershipIncludingStoredNil() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_removal_check"))
        let source = #"""
            typealias Names = Set<String>
            func clear(_ texts: inout Names, _ map: inout [String: Int?], key: String) {
                if texts.contains(key) { texts.remove(key) }
                if map.keys.contains(key) { _ = map.removeValue(forKey: key) }
                if map[key] != nil { map.removeValue(forKey: key) }
                if nil != map.index(forKey: key) { map[key] = nil }
                if let _ = map[key] { map[key] = nil }
                var local = map
                if local.keys.contains("gone") { local["gone"] = nil }
                if let unused = local[key] { local[key] = nil }
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [3, 4, 5, 6, 7, 9, 10])
        #expect(results.allSatisfy { $0.severity == .error })
        #expect(results.contains { $0.reason.contains("_ = texts.remove(key)") })
        #expect(results.contains { $0.reason.contains("map[key] = nil") })
    }

    @Test
    func preservesOtherActionsBranchesObservableBindingsAndUnstableKeys() throws {
        let config = try #require(makeConfig(nil, "redundant_removal_check"))
        let source = #"""
            func change(_ ids: inout Set<Int>, _ other: inout Set<Int>, key: Int) {
                var watched = ids { didSet { print(watched.count) } }
                if watched.contains(key) { watched.remove(key) }
                if ids.contains(key) { print(key); ids.remove(key) }
                if ids.contains(key) { ids.remove(key) } else { print(false) }
                if ids.contains(key), key > 0 { ids.remove(key) }
                if ids.contains(key) { other.remove(key) }
                if ids.contains(1) { ids.remove(2) }
                func next() -> Int { print(key); return key }
                if ids.contains(next()) { ids.remove(next()) }
            }
            func optionals(_ map: inout [Int: Int?], key: Int) {
                if map[key] == nil { map[key] = nil }
                if let stored = map[key], stored != nil { map[key] = nil }
            }
            func shadow(_ map: inout [Int: Int], key: Int) {
                if let key = map[key] { map.removeValue(forKey: key) }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesOverloadsAndUserHashingOrEquality() throws {
        let config = try #require(makeConfig(nil, "redundant_removal_check"))
        let source = #"""
            struct Key: Hashable {
                let id: Int
                func hash(into hasher: inout Hasher) { print(id); hasher.combine(id) }
            }
            extension Set where Element == Int {
                func contains(_ value: Int) -> Bool { value == 0 }
            }
            extension Dictionary where Key == String, Value == Int {
                mutating func removeValue(forKey key: String) { print(key) }
            }
            func change(_ ids: inout Set<Int>, _ keys: inout Set<Key>, _ map: inout [String: Int], key: Key) {
                if ids.contains(1) { ids.remove(1) }
                if keys.contains(key) { keys.remove(key) }
                if map.keys.contains("x") { map.removeValue(forKey: "x") }
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
