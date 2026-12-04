import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct NestedDictionaryChainRuleTests {
    @Test
    func keepsEachOptionalLevelAndTheResolvedKeys() throws {
        let config = try #require(makeConfig(["severity": "error"], "nested_dictionary_chain"))
        let code = """
            typealias Store = [String: [Int: Int?]]
            func read(_ d: Store, _ first: String, _ last: Int) -> Int?? {
                if let inner = d[first] { return inner[last] } else { return nil }
            }
            func guarded(_ d: Store) -> Int?? {
                guard let inner = d["é"] else { return nil }
                return inner[1]
            }
            func expression(_ d: Store) -> Int?? {
                if let inner = d["α"] { inner[2] } else { nil }
            }
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [3, 6, 10])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func keepsPromotionsCustomDefaultsThrowsAndOtherUses() throws {
        let config = try #require(makeConfig(nil, "nested_dictionary_chain"))
        let code = """
            struct Failed: Error {}
            func promoted(_ d: [Int: [Int: Bool]]) -> Bool?? {
                if let inner = d[1] { return inner[2] } else { return nil }
            }
            func missing(_ d: [Int: [Int: Bool]]) throws -> Bool? {
                guard let inner = d[1] else { throw Failed() }; return inner[2]
            }
            func use(_ d: [Int: [Int: Bool]]) -> Bool? {
                if let inner = d[1] { print(inner); return inner[2] } else { return nil }
            }
            func wrong(_ d: [Int: [Int: Bool]], _ other: [Int: Bool]) -> Bool? {
                if let _ = d[1] { return other[2] } else { return nil }
            }
            func fallback(_ d: [Int: [Int: Bool]]) -> Bool? {
                if let inner = d[1] { return inner[2, default: true] } else { return nil }
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func excludesAUserDefinedDictionarySubscript() throws {
        let config = try #require(makeConfig(nil, "nested_dictionary_chain"))
        let code = """
            extension Dictionary where Key == Int, Value == Bool {
                subscript(_ input: Int) -> Bool? { false }
            }
            func f(_ d: [String: [Int: Bool]]) -> Bool? {
                if let inner = d["key"] { return inner[1] } else { return nil }
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
