import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InconsistentHashableFieldsRuleTests {
    @Test
    func reportsTheSpecificIndependentOrUnnormalizedField() throws {
        let config = try #require(makeConfig(["severity": "error"], "inconsistent_hashable_fields"))
        let source = """
            struct Synthesized: Hashable {
                let id: Int, note: String
                static func == (a: Self, b: Self) -> Bool { a.id == b.id }
            }
            struct Manual: Hashable {
                let id: Int, title: String, note: String
                static func == (a: Self, b: Self) -> Bool {
                    return a.id == b.id && a.title.lowercased() == b.title.lowercased()
                }
                func hash(into h: inout Hasher) {
                    h.combine(id)
                    h.combine(self.title)
                    h.combine(note)
                }
            }
            """
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [2, 12, 13])
        #expect(findings.contains { $0.reason.contains("`title`") && $0.reason.contains("normalized") })
        #expect(findings.contains { $0.reason.contains("`note`") && $0.reason.contains("ignores") })
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesMatchingNormalizationsAndCustomInvariants() throws {
        let config = try #require(makeConfig(nil, "inconsistent_hashable_fields"))
        let source = """
            struct Normalized: Hashable {
                let key: String, detail: String
                static func == (a: Self, b: Self) -> Bool {
                    a.key.lowercased() == b.key.lowercased() && b.detail == a.detail
                }
                func hash(into h: inout Hasher) { h.combine(key.lowercased()) }
            }
            struct Correlated: Hashable {
                let id: Int, double: Int
                init(_ id: Int) { self.id = id; double = id * 2 }
                static func == (a: Self, b: Self) -> Bool { a.id == b.id }
            }
            struct Legacy: Hashable {
                let id: Int, note: String
                var hashValue: Int { id }
                static func == (a: Self, b: Self) -> Bool { a.id == b.id }
            }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
