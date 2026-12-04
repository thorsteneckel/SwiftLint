import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FilePermissionAPIRuleTests {
    #if os(macOS)
        @Test
        func verifiesPermissionValuesAcrossFoundationAttributeConsumers() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_permission_api"))
            let source = #"""
                import Foundation
                import System
                typealias Mode = FilePermissions
                func write(_ fm: FileManager, _ path: String, _ url: URL, _ mode: Mode) throws {
                    try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
                    _ = fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: mode as Any])
                    try fm.createDirectory(at: url, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: FilePermissions.ownerReadWrite])
                    try fm.createDirectory(atPath: path, withIntermediateDirectories: false,
                                           attributes: [.posixPermissions: [FilePermissions.ownerRead, .groupRead]])
                    try fm.setAttributes([.posixPermissions: NSNumber(value: mode.rawValue)], ofItemAtPath: path)
                    try fm.setAttributes([.posixPermissions: mode.rawValue], ofItemAtPath: path)
                    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 6, 8, 10])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("Combine") })
        }

        @Test
        func checksOnlyRequestedPathChmodOctalAccessBits() throws {
            let config = try #require(makeConfig(["prefer_typed_chmod": true], "file_permission_api"))
            let source = #"""
                import Darwin
                import System
                func update(_ fd: Int32, _ path: String, _ bits: mode_t) {
                    _ = Darwin.chmod(path, 0o600)
                    _ = Darwin.chmod(path, 0o64_0)
                    _ = Darwin.chmod(path, 0o000)
                    _ = Darwin.chmod(path, 0o4755)
                    _ = Darwin.fchmod(fd, 0o600)
                    _ = Darwin.lchmod(path, 0o600)
                    _ = Darwin.fchmodat(fd, path, 0o600, AT_SYMLINK_NOFOLLOW)
                    _ = Darwin.chmod(path, bits)
                    _ = Darwin.chmod(path, FilePermissions.ownerReadWrite.rawValue)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6])
            #expect(results.contains { $0.reason.contains("System.FilePermissions.ownerReadWrite.rawValue") })
            #expect(results.contains { $0.reason.contains(".ownerReadWrite, .groupRead") })
            #expect(results.contains { $0.reason.contains("System.FilePermissions().rawValue") })

            let defaults = try #require(makeConfig(nil, "file_permission_api"))
            #expect(violations(Example(code: source), config: defaults, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesSharedPOSIXCodeAndCustomOverloads() throws {
            let config = try #require(makeConfig(["prefer_typed_chmod": true], "file_permission_api"))
            let source = #"""
                import Darwin
                import Foundation
                struct FilePermissions { let rawValue: UInt16 }
                struct Local {
                    func setAttributes(_ attrs: [FileAttributeKey: Any], ofItemAtPath path: String) {}
                    func chmod(_ path: String, _ mode: UInt16) -> Int { 0 }
                }
                func apply(_ path: String, _ mode: FilePermissions) throws {
                    try FileManager.default.setAttributes([.extensionHidden: mode], ofItemAtPath: path)
                    Local().setAttributes([.posixPermissions: mode], ofItemAtPath: path)
                    _ = Local().chmod(path, 0o640)
                    _ = Darwin.chmod(path, 0o640)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
