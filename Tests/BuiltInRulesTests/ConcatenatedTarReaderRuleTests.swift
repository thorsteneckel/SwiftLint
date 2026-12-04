import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ConcatenatedTarReaderRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheCReaderAndItsBoundedImporter() throws {
        let header = """
            #include <stddef.h>
            struct archive;
            int archive_read_support_format_tar(struct archive *);
            int archive_read_support_format_zip(struct archive *);
            int archive_read_set_format_option(struct archive *, const char *, const char *, const char *);
            int archive_read_open_memory(struct archive *, const void *, size_t);
            """
        let module = URL.cwd.appending(path: "CArchive", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: module, withIntermediateDirectories: true)
        try header.write(to: module.appending(path: "archive.h"), atomically: true, encoding: .utf8)
        try "module CArchive { header \"archive.h\" export * }".write(
            to: module.appending(path: "module.modulemap"), atomically: true, encoding: .utf8
        )
        let path = URL.cwd.appending(path: "Reader.swift")
        let code = """
            import CArchive
            func plain(_ reader: OpaquePointer?) {
                _ = archive_read_support_format_tar(reader)
                _ = archive_read_set_format_option(reader, "tar", "read_concatenated_archives", "1")
            }
            func bounded(_ reader: OpaquePointer?, _ data: UnsafeRawBufferPointer) -> Int32 {
                _ = archive_read_support_format_tar(reader)
                _ = archive_read_set_format_option(reader, "tar", "read_concatenated_archives", "1")
                return archive_read_open_memory(reader, data.baseAddress, min(data.count, 128))
            }
            func other(_ reader: OpaquePointer?) {
                _ = archive_read_support_format_zip(reader)
                _ = archive_read_set_format_option(reader, "tar", "read_concatenated_archives", "1")
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let inputs = ["-module-name", "Fixture", "-I", module.filepath, path.filepath]
        let args = inputs + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let policy: [String: Any] = ["function": "Fixture.bounded(_:_:)", "maximum_bytes": 128]
        let rule = try ConcatenatedTarReaderRule(configuration: ["bounded_readers": [policy]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4])
    }
}
