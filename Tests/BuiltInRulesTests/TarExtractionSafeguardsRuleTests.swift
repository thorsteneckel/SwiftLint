import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct TarExtractionSafeguardsRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksAllThreeProtectionsInExternalImporters() throws {
        let header = """
            struct archive; struct archive_entry;
            int archive_read_extract(struct archive *, struct archive_entry *, int);
            #define ARCHIVE_EXTRACT_SECURE_NOABSOLUTEPATHS (0x10000)
            #define ARCHIVE_EXTRACT_SECURE_NODOTDOT (0x0200)
            #define ARCHIVE_EXTRACT_SECURE_SYMLINKS (0x0100)
            """
        let module = URL.cwd.appending(path: "CArchive", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
        try header.write(to: module.appending(path: "archive.h"), atomically: true, encoding: .utf8)
        try "module CArchive { header \"archive.h\" export * }".write(
            to: module.appending(path: "module.modulemap"), atomically: true, encoding: .utf8
        )
        let path = URL.cwd.appending(path: "Import.swift")
        let code = """
            import CArchive
            func unpack(_ reader: OpaquePointer?, _ entry: OpaquePointer?) {
                let relative = ARCHIVE_EXTRACT_SECURE_NOABSOLUTEPATHS | ARCHIVE_EXTRACT_SECURE_NODOTDOT
                _ = archive_read_extract(reader, entry, relative)
                _ = archive_read_extract(reader, entry, relative | ARCHIVE_EXTRACT_SECURE_SYMLINKS)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let inputs = ["-module-name", "Fixture", "-I", module.filepath, path.filepath]
        let args = inputs + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let config = ["untrusted_tar_functions": ["Fixture.unpack(_:_:)"]]
        let rule = try TarExtractionSafeguardsRule(configuration: config)
        let violations = rule.validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [4])
        #expect(violations.first?.reason.contains("ARCHIVE_EXTRACT_SECURE_SYMLINKS") == true)
        #expect(TarExtractionSafeguardsRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
