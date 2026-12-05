import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SwitchForTypeChecksRuleTests {
    @Test
    func checksOrderedDisjunctionsAndIfChains() throws {
        let config = try #require(makeConfig(["severity": "error"], "switch_for_type_checks"))
        let source = """
            class Parent {}
            final class Child: Parent {}
            protocol Named {}
            func classify(_ payload: Any, _ object: AnyObject) {
                let value = payload
                if (value is Int || value is Swift.String) || value is Named { print(value) }
                if object is Child { print(1) } else if object is Parent { print(2) } else { print(3) }
            }
            """
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [6, 7])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func skipsSideEffectsAliasedTypesAndChangedBreakTargets() throws {
        let config = try #require(makeConfig(nil, "switch_for_type_checks"))
        let source = """
            typealias Number = Int
            typealias Object = AnyObject
            func classify(_ a: Any, _ b: Any, _ get: () -> Any) {
                if a is Number || a is Int { print(0) }
                if a is Object || a is String { print(0) }
                if a is String || b is Int { print(0) }
                if get() is String || get() is Int { print(0) }
                var changing = a
                if changing is Int || changing is String { changing = b }
                while true { if a is Int || a is String { break }; break }
                if a is String, b is Int { print(0) }
            }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
