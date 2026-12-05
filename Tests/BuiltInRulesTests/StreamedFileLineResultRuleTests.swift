import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StreamedFileLineResultRuleTests {
    #if os(macOS)
        @Test
        func findsLoopAndReductionResultsOnLocalFileURLs() throws {
            let config = try #require(makeConfig(["severity": "error"], "streamed_file_line_result"))
            let source = #"""
                import Foundation
                func count(_ url: URL) async throws -> Int {
                    guard url.isFileURL else { return 0 }
                    var lines: [String] = []
                    for try await line in url.lines { lines.append(line) }
                    return lines.count
                }
                func empty() async throws -> Bool {
                    let file = URL(fileURLWithPath: "/tmp/example")
                    var all = [String]()
                    for try await item in file.lines { all.append(item) }
                    return all.isEmpty
                }
                func first(_ file: URL) async throws -> String? {
                    guard file.isFileURL else { return nil }
                    return try await file.lines.reduce(into: [String]()) { $0.append($1) }.first
                }
                func last() async throws -> String? {
                    let file = URL(fileURLWithPath: "/tmp/example")
                    return try await file.lines.reduce(into: [String]()) { $0.append($1) }.last
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 12, 16, 20])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func keepsReusedBuffersEffectsSeedsDecodersAndUnknownDestinations() throws {
            let config = try #require(makeConfig(["severity": "error"], "streamed_file_line_result"))
            let source = #"""
                import Foundation
                func effects(_ file: URL) async throws -> Int {
                    guard file.isFileURL else { return 0 }
                    var lines: [String] = []
                    for try await line in file.lines { print(line); lines.append(line) }
                    return lines.count
                }
                func keeps(_ file: URL) async throws -> Int {
                    guard file.isFileURL else { return 0 }
                    var lines: [String] = []
                    for try await line in file.lines { lines.append(line) }
                    print(lines)
                    return lines.count
                }
                func remember() async throws -> Int {
                    let file = URL(fileURLWithPath: "/tmp/input")
                    return try await file.lines.reduce(into: ["header"]) { $0.append($1) }.count
                }
                func decode(_ file: URL) throws -> Int {
                    try String(contentsOf: file, encoding: .utf16).split(whereSeparator: \.isNewline).count
                }
                func remote(_ url: URL) async throws -> Int {
                    try await url.lines.reduce(into: [String]()) { $0.append($1) }.count
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func rejectsProjectArrayInitializationAndProjectedOverloads() throws {
            let config = try #require(makeConfig(["severity": "error"], "streamed_file_line_result"))
            let source = #"""
                import Foundation
                extension Array where Element == String {
                    init() { self = ["extra"] }
                }
                extension AsyncLineSequence where Base == URL.AsyncBytes {
                    func reduce(_ value: Int, _ f: (Int, String) -> Int) async throws -> Int { 42 }
                }
                func seeded(_ file: URL) async throws -> String? {
                    guard file.isFileURL else { return nil }
                    return try await file.lines.reduce(into: [String]()) { $0.append($1) }.last
                }
                func altered(_ file: URL) async throws -> Int {
                    guard file.isFileURL else { return 0 }
                    var buffer: [String] = []
                    for try await line in file.lines { buffer.append(line) }
                    return buffer.count
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
