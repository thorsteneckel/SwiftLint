import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DirectDataFileWriteRuleTests {
    #if os(macOS)
        @Test
        func checksOneShotWritesAndBothBooleanAtomicityModes() throws {
            let config = try #require(makeConfig(["severity": "error"], "direct_data_file_write"))
            let source = #"""
                import Foundation
                func write(_ bytes: Data) throws {
                    let path = URL(fileURLWithPath: "/tmp/example")
                    try (bytes as NSData).write(to: path, options: [])
                    try NSData(data: bytes).write(to: path, options: .atomic)
                    try (bytes as Foundation.NSData).write(to: path, options: [.withoutOverwriting])
                    let copy = NSData(data: bytes)
                    try copy.write(to: path, options: [.atomic])
                }
                func save(_ bytes: Data, _ destination: URL) -> Bool {
                    guard destination.isFileURL else { return false }
                    return (bytes as NSData).write(to: destination, atomically: true)
                }
                func writeIfAllowed(_ bytes: Data, _ target: URL) -> Bool {
                    guard target.isFileURL else { return false }
                    let copy = Foundation.NSData(data: bytes)
                    return copy.write(to: target, atomically: false)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 8, 12, 17])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("Boolean success") })
        }

        @Test
        func keepsNativeWritesStreamsArbitraryObjectsAndUnknownPolicies() throws {
            let config = try #require(makeConfig(["severity": "error"], "direct_data_file_write"))
            let source = #"""
                import Foundation
                func preserve(_ bytes: Data, _ url: URL, _ object: NSData, _ flag: Bool) throws {
                    let local = URL(fileURLWithPath: "/tmp/example")
                    try bytes.write(to: local, options: .atomic)
                    try object.write(to: local, options: [])
                    try (bytes as NSData).write(to: url, options: .atomic)
                    _ = (bytes as NSData).write(to: local, atomically: flag)
                    try (bytes as NSData).write(to: local, options: .completeFileProtection)
                    let copy = NSData(data: bytes)
                    print(copy.length)
                    try copy.write(to: local, options: [])
                    let handle = try FileHandle(forWritingTo: local)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: bytes)
                    _ = FileManager.default.createFile(atPath: local.path, contents: bytes)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func rejectsAReplacementThatSelectsAProjectOverload() throws {
            let config = try #require(makeConfig(["severity": "error"], "direct_data_file_write"))
            let source = #"""
                import Foundation
                extension Data {
                    func write(to url: URL, options: [Int]) throws {}
                }
                func write(_ bytes: Data) throws {
                    let local = URL(fileURLWithPath: "/tmp/example")
                    try (bytes as NSData).write(to: local, options: [])
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func keepsSubclassAndUnrelatedObjectWrites() throws {
            let config = try #require(makeConfig(["severity": "error"], "direct_data_file_write"))
            let source = #"""
                import Foundation
                class Writer: NSData {
                    override func write(to url: URL, options mask: NSData.WritingOptions = []) throws {}
                }
                func write(_ bytes: Data, _ object: Writer, _ url: URL) throws {
                    guard url.isFileURL else { return }
                    try object.write(to: url, options: [])
                }
                struct Box {
                    init(data: Data) {}
                    func write(to url: URL, options: NSData.WritingOptions) throws {}
                }
                func save(_ data: Data, to url: URL) throws {
                    guard url.isFileURL else { return }
                    try Box(data: data).write(to: url, options: .withoutOverwriting)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
