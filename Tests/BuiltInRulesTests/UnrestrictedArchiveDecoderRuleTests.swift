#if canImport(Darwin)
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnrestrictedArchiveDecoderRuleTests {
    @Test
    func distinguishesTheActualExternalMethodInputsFromLocalFixtures() throws {
        let config = try #require(makeConfig([
            "severity": "error",
            "external_data_inputs": ["main.inspect(_:local:).sample"],
        ], "unrestricted_archive_decoder"))
        let source = #"""
            import Foundation
            @available(*, unavailable)
            func inspect(_ sample: Data, local: Data) throws {
                let external = sample
                _ = try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(external)
                _ = NSKeyedUnarchiver.unarchiveObject(with: external)
                _ = try NSKeyedUnarchiver.unarchivedObject(ofClass: NSString.self, from: external)
                _ = try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(local)
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [5, 6])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test
    func checksTheSecuritySettingOnTheProvenReader() throws {
        let config = try #require(makeConfig([
            "external_data_inputs": ["main.inspect(_:local:).sample"],
        ], "unrestricted_archive_decoder"))
        let source = #"""
            import Foundation
            @available(*, unavailable)
            func inspect(_ sample: Data, local: Data) throws {
                let external = try NSKeyedUnarchiver(forReadingFrom: sample)
                let other = try NSKeyedUnarchiver(forReadingFrom: local)
                let alias = external
                let disabled = false
                alias.requiresSecureCoding = disabled
                other.requiresSecureCoding = false
                external.requiresSecureCoding = true
                let legacy = NSKeyedUnarchiver(forReadingWith: sample)
                _ = legacy.decodeObject(forKey: "fixture")
                let reviewed = NSKeyedUnarchiver(forReadingWith: sample)
                reviewed.requiresSecureCoding = true
                _ = reviewed.decodeObject(of: NSString.self, forKey: "fixture")
            }
            """#
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [8, 12])
    }

    @Test
    func keepsTheNetworkBoundaryInsideAMigration() throws {
        let config = try #require(makeConfig([
            "local_migration_usrs": ["s:4main7migrateyy10Foundation4DataVKF"],
        ], "unrestricted_archive_decoder"))
        let source = #"""
            import Foundation
            func migrate(_ saved: Data) throws {
                guard saved.isEmpty else { return }
                let url = URL(string: "https://archive.example.invalid/fixture")!
                let downloaded = try Data(contentsOf: url)
                let reader = try NSKeyedUnarchiver(forReadingFrom: downloaded)
                reader.requiresSecureCoding = false
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true)
            .compactMap(\.location.line) == [7])
    }

    @Test
    func acceptsATrustedHistoricalMigrationAndAConcreteClassList() throws {
        let config = try #require(makeConfig([
            "external_data_inputs": ["main.migrate(_:).saved"],
            "local_migration_usrs": ["s:4main7migrateyy10Foundation4DataVKF"],
        ], "unrestricted_archive_decoder"))
        let source = #"""
            import Foundation
            func migrate(_ saved: Data) throws {
                guard saved.isEmpty else { return }
                _ = try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(saved)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
#endif
