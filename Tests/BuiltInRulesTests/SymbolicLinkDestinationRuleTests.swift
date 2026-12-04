import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SymbolicLinkDestinationRuleTests {
    #if os(macOS)
        @Test
        func checksGuardedAndLiteralPathStrings() throws {
            let config = try #require(makeConfig(["severity": "error"], "symbolic_link_destination"))
            let source = #"""
                import Darwin
                import Foundation
                func target(_ name: String) -> String? {
                    guard !name.utf8.contains(0) else { return nil }
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = readlink(name, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                func bundledTarget() -> String? {
                    var raw = [CChar](repeating: 0, count: Int(PATH_MAX))
                    let count = Darwin.readlink("Config/current", &raw, raw.count)
                    guard count >= 0 else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: raw, length: count)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 12])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func retainsDifferentBufferDecodingErrorAndResolutionContracts() throws {
            let config = try #require(makeConfig(["severity": "error"], "symbolic_link_destination"))
            let source = #"""
                import Darwin
                import Foundation
                func unguarded(_ path: String) -> String? {
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = readlink(path, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                func short(_ path: String) -> String? {
                    guard !path.utf8.contains(0) else { return nil }
                    var buf = [Int8](repeating: 0, count: 24)
                    let used = readlink(path, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                func customDecoding(_ path: String) -> String? {
                    guard !path.utf8.contains(0) else { return nil }
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = readlink(path, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return String(bytes: buf.prefix(used).map { UInt8(bitPattern: $0) }, encoding: .utf8)
                }
                func differentError(_ path: String) -> String? {
                    guard !path.utf8.contains(0) else { return nil }
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = readlink(path, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return String(errno) }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                func resolved(_ path: String) -> String? {
                    URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                }
                func nulLiteral(_ path: String) -> String? {
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = readlink("Config/current\0other", &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func retainsAUserDefinedReadlink() throws {
            let config = try #require(makeConfig(["severity": "error"], "symbolic_link_destination"))
            let source = #"""
                import Darwin
                import Foundation
                func readlink(_ path: String, _ buffer: inout [Int8], _ count: Int) -> Int { -1 }
                func target(_ path: String) -> String? {
                    guard !path.utf8.contains(0) else { return nil }
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = readlink(path, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }

        @Test
        func retainsAUserDefinedIntegerConversion() throws {
            let config = try #require(makeConfig(["severity": "error"], "symbolic_link_destination"))
            let source = #"""
                import Darwin
                import Foundation
                extension Int { init(_ ignored: Int32) { self = 4 } }
                func target(_ path: String) -> String? {
                    guard !path.utf8.contains(0) else { return nil }
                    var buf = [Int8](repeating: 0, count: Int(PATH_MAX))
                    let used = Darwin.readlink(path, &buf, buf.count)
                    guard used >= 0, used < buf.count else { return nil }
                    return FileManager.default.string(withFileSystemRepresentation: buf, length: used)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.isEmpty)
        }
    #endif
}
