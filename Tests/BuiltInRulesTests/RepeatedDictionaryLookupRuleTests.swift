import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RepeatedDictionaryLookupRuleTests {
    @Test
    func resolvesImmediateReadsAndPreservesBothOptionalLevels() throws {
        let config = try #require(makeConfig(["severity": "error"], "repeated_dictionary_lookup"))
        let source = #"""
            func consume(_ value: Int?) { print(value as Any) }
            func wrapped(_ map: [Int: Int?], key: Int) -> Int?? {
                if map.keys.contains(key) { return map[key] }
                return nil
            }
            func forced(_ map: [Int: Int?], key: Int) -> Int? {
                guard map.index(forKey: key) != nil else { return nil }
                return map[key]!
            }
            func run(_ map: [Int: Int?], key: Int) {
                if map[key] != nil { let value = map[key]!; consume(value) }
                if let _ = map[key] { consume(map[key]!) }
                if let entry = map[key] { print(map[key] as Any); _ = entry }
            }
            func existing(_ map: [Int: Int?], key: Int) -> Int?? {
                guard let entry = map[key] else { return nil }
                let result = map[key]
                _ = entry
                return result
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [3, 7, 11, 12, 16])
        #expect(results.allSatisfy { $0.severity == .error })
        #expect(results.contains { $0.reason.contains("Swift.Optional.some(entry)") })
        #expect(results.contains { $0.reason.contains("if let storedValue = map[key]") })
    }

    @Test
    func preservesMutationsDefaultSubscriptsAndDeferredReads() throws {
        let config = try #require(makeConfig(nil, "repeated_dictionary_lookup"))
        let source = #"""
            func delayed(_ value: @autoclosure () -> Int) { _ = value }
            func read(_ map: inout [Int: Int], other: [Int: Int], key: Int) -> Int? {
                if map.keys.contains(key) { map.removeValue(forKey: key); return map[key] }
                if map.keys.contains(key) { return other[key] }
                if map.keys.contains(key) { return map[key, default: 42] }
                if map.keys.contains(key) { delayed(map[key]!) }
                if map.keys.contains(key), key > 0 { return map[key] }
                if let index = map.index(forKey: key) { let found = map[key]; _ = index; return found }
                func choose() -> Int { print(key); return key }
                if map.keys.contains(choose()) { return map[choose()] }
                return nil
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func preservesCustomHashingGettersAndOverloads() throws {
        let config = try #require(makeConfig(nil, "repeated_dictionary_lookup"))
        let source = #"""
            struct ID: Hashable {
                let raw: Int
                func hash(into hasher: inout Hasher) { print(raw); hasher.combine(raw) }
            }
            var computed: [Int: Int] { print("read"); return [1: 2] }
            extension Dictionary.Keys where Key == String, Value == Int {
                func contains(_ key: String) -> Bool { key == "chosen" }
            }
            func run(_ custom: [ID: Int], _ words: [String: Int], id: ID) -> Int? {
                if custom.keys.contains(id) { return custom[id] }
                if computed.keys.contains(1) { return computed[1] }
                if words.keys.contains("x") { return words["x"] }
                return nil
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
