import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SmallFileCompleteReadRuleTests {
    #if os(macOS)
        @Test
        func checksCompleteReadsAndTheirEmptyInputPolicies() throws {
            let config = try #require(makeConfig(["severity": "error"], "small_file_complete_read"))
            let source = #"""
                import Foundation
                func readSome(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 64 * 1024 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                func readAll(_ url: URL) -> Data {
                    guard url.isFileURL, let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                          info.isRegularFile == true, let bytes = info.fileSize, bytes < 32_769 else { return Data() }
                    return (try? FileHandle(forReadingFrom: url).readToEnd()) ?? Data()
                }
                func closed(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard info.isRegularFile == true, let bytes = info.fileSize, bytes < 1000 else { return nil }
                    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
                    defer { try? handle.close() }
                    return try? handle.readToEnd()
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 11, 19])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("empty-data error fallback") })
        }

        @Test
        func keepsLargeFilesStreamsUnknownSizesAndVisibleErrors() throws {
            let config = try #require(makeConfig(["severity": "error"], "small_file_complete_read"))
            let source = #"""
                import Foundation
                func tooLarge(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 8_000_000 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                func unknown(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                func network(_ url: URL) throws -> Data? {
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                func stream(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                func propagates(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try FileHandle(forReadingFrom: url).readToEnd()
                }
                func different(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url.appendingPathComponent("other")).readToEnd()
                }
                func handlesClose(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    let handle = try FileHandle(forReadingFrom: url)
                    let data = try? handle.readToEnd()
                    try handle.close()
                    return data
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func skipsExplicitInheritedAndProtocolMainActorIsolation() throws {
            let config = try #require(makeConfig(["severity": "error"], "small_file_complete_read"))
            let source = #"""
                import Foundation
                @MainActor
                func mainActor(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                @MainActor final class ViewModel {
                func inherited(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                }
                @MainActor protocol Worker { func witness(_ url: URL) throws -> Data? }
                struct Handler: Worker {
                func witness(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func skipsProjectFileAPIs() throws {
            let config = try #require(makeConfig(["severity": "error"], "small_file_complete_read"))
            let source = #"""
                import Foundation
                struct FileHandle {
                    init(forReadingFrom: URL) throws {}
                    func readToEnd() throws -> Data? { nil }
                }
                func read(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func skipsAnOverloadThatChangesTheEmptyFilePolicy() throws {
            let config = try #require(makeConfig(nil, "small_file_complete_read"))
            let source = #"""
                import Foundation
                extension Optional where Wrapped == Data {
                    func flatMap(_ closure: (Data) -> Data?) -> Data? { nil }
                }
                func read(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 1000 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func acceptsAProjectSpecificSizeLimit() throws {
            let config = try #require(makeConfig(["maximum_file_size": 96_000], "small_file_complete_read"))
            let source = #"""
                import Foundation
                func medium(_ url: URL) throws -> Data? {
                    guard url.isFileURL else { return nil }
                    let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard info.isRegularFile == true, let size = info.fileSize, size <= 96_000 else { return nil }
                    return try? FileHandle(forReadingFrom: url).readToEnd()
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6])
            let defaults = try #require(makeConfig(nil, "small_file_complete_read"))
            #expect(violations(Example(code: source), config: defaults, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
