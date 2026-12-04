@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct OctalFilePermissionsRuleTests {
    @Test
    func preservesNumericValuesInFoundationAttributes() throws {
        let config = try #require(makeConfig(nil, OctalFilePermissionsRule.identifier))
        let example = Example(code: """
            import Foundation
            func permissions(_ path: String, mode: Int) throws {
                let manager = FileManager.default
                try manager.setAttributes([.posixPermissions: 644], ofItemAtPath: path)
                _ = manager.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0x1A4])
                try manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
                try manager.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
                try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
                try manager.setAttributes([.referenceCount: 420], ofItemAtPath: path)
            }
            """)
        let results = violations(example, config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [4, 5])
        #expect(results.map(\.reason) == [
            "Use 0o1204 to preserve the value of 644 in setAttributes",
            "Use 0o644 to preserve the value of 0x1A4 in createFile",
        ])
    }

    @Test
    func checksOnlyTheModeArgumentOfSystemFunctions() throws {
        let config = try #require(makeConfig(nil, OctalFilePermissionsRule.identifier))
        let example = Example(code: """
            #if canImport(Darwin)
            import Darwin
            #elseif canImport(Glibc)
            import Glibc
            #endif
            #if canImport(Darwin) || canImport(Glibc)
            func configure(_ path: String) {
                _ = chmod(path, 4_20)
                _ = open(path, O_CREAT | O_WRONLY, 0b110100100)
                _ = open(path, 420)
                _ = mkdir(path, 0o755)
            }
            #endif
            """)
        #if canImport(Darwin) || canImport(Glibc)
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [8, 9])
        #else
        #expect(violations(example, config: config, requiresFileOnDisk: true).isEmpty)
        #endif
    }
}
