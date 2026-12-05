import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SecretRandomnessSourceRuleTests {
    @Test
    func checksOnlyDeclaredSecretInputsAndTheirRandomSource() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "secret_inputs": ["1|s:4main7observeyys5UInt8VF"],
            "deterministic_generator_types": ["main.Simulation"],
            "approved_generator_types": ["Swift.SystemRandomNumberGenerator"],
        ], "secret_randomness_source"))
        let source = #"""
            struct Simulation: RandomNumberGenerator { mutating func next() -> UInt64 { 4 } }
            func observe(_ value: UInt8) {}
            func draw(_ generator: inout Simulation) {
                let sample = UInt8.random(in: 0...10, using: &generator)
                _ = UInt8.random(in: 0...10, using: &generator)
                observe(sample)
                observe(UInt8.random(in: 0...10))
                var system = SystemRandomNumberGenerator()
                observe(UInt8.random(in: 0...10, using: &system))
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4])
        #expect(findings.allSatisfy { $0.severity == .error && $0.reason.contains("deterministic generator") })
    }

    @Test
    func recognizesTheRandomNumberGeneratorRequirement() throws {
        let config = try #require(makeConfig([
            "secret_inputs": ["1|s:4main7observeyys6UInt64VF"],
            "deterministic_generator_types": ["main.Simulation"],
        ], "secret_randomness_source"))
        let source = #"""
            struct Simulation: RandomNumberGenerator { mutating func next() -> UInt64 { 4 } }
            struct Counter { func next() -> UInt64 { 4 } }
            func observe(_ value: UInt64) {}
            func draw(_ generator: inout Simulation, counter: Counter) {
                observe(generator.next())
                observe(counter.next())
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [5])
    }

    #if canImport(Security)
    @Test
    func checksTheStatusOfTheWriteToTheBufferBeingConsumed() throws {
        let config = try #require(makeConfig([
            "secret_inputs": ["1|s:4main6recordyySays5UInt8VGF"],
        ], "secret_randomness_source"))
        let source = #"""
            import Security
            func record(_ sample: [UInt8]) {}
            func simulate() {
                var checked = [UInt8](repeating: 0, count: 8)
                var unchecked = [UInt8](repeating: 0, count: 8)
                let status = SecRandomCopyBytes(kSecRandomDefault, 8, &checked)
                guard status == errSecSuccess else { return }
                record(checked)
                _ = SecRandomCopyBytes(kSecRandomDefault, 8, &unchecked)
                record(unchecked)
                if SecRandomCopyBytes(kSecRandomDefault, 8, &checked) == errSecSuccess {
                    record(checked)
                }
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [10])
        #expect(findings.allSatisfy { $0.reason.contains("SecRandomCopyBytes") })
    }
    #endif

    @Test
    func rejectsOverlappingGeneratorProfilesAndInvalidInputPositions() {
        #expect(makeConfig(["secret_inputs": ["0|s:sample"]], "secret_randomness_source") == nil)
        #expect(makeConfig([
            "approved_generator_types": ["Game.Sample"],
            "deterministic_generator_types": ["Game.Sample"],
        ], "secret_randomness_source") == nil)
    }
}
