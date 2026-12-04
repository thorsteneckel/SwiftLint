@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ExcessiveFilePermissionsRuleTests {
    @Test
    func appliesSeparatePoliciesToFileAndDirectoryCreation() throws {
        let options = [
            "file_forbidden_bits": "0o077",
            "directory_forbidden_bits": "0o002",
            "existing_item_forbidden_bits": "0o000",
        ]
        let config = try #require(makeConfig(options, ExcessiveFilePermissionsRule.identifier))
        let example = Example(code: """
            import Foundation
            func configure(_ path: String, dynamic: Int) throws {
                let shared = 0o640
                let manager = FileManager.default
                _ = manager.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: shared])
                try manager.createDirectory(atPath: path, withIntermediateDirectories: false,
                                            attributes: [.posixPermissions: 0o770])
                try manager.setAttributes([.posixPermissions: 0o777], ofItemAtPath: path)
                _ = manager.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: dynamic])
            }
            """)
        let results = violations(example, config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line) == [5])
        #expect(results.first?.reason == "createFile requests 0o640, including prohibited bits 0o040")
    }

    @Test
    func validatesPermissionMasks() throws {
        let mask = try PermissionMask(fromAny: "0o0077", context: ExcessiveFilePermissionsRule.identifier)
        #expect(mask.bits == 0o77)
        #expect(PermissionMask.octal(mask.bits) == "0o077")
        for invalid in ["7", "0o8", "0o10000", "0o"] {
            #expect(throws: Issue.self) {
                try PermissionMask(fromAny: invalid, context: ExcessiveFilePermissionsRule.identifier)
            }
        }
    }
}
