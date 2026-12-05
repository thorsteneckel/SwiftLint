import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileURLReachabilityRuleTests {
    #if os(macOS)
        @Test
        func handlesStatusChecksThatExplicitlyIncludeBrokenLinks() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_url_reachability"))
            let source = #"""
                import Foundation
                func checked() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return FileManager.default.fileExists(atPath: url.path) ||
                        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                }
                func attrs() -> Bool {
                    let fm = FileManager.default
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                        || fm.fileExists(atPath: url.path)
                }
                func fallback() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return ((try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) ?? false)
                        || FileManager.default.fileExists(atPath: url.path)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 12, 17])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func preservesExistenceLinkTextPermissionsAndImmediateOperations() throws {
            let config = try #require(makeConfig(nil, "file_url_reachability"))
            let source = #"""
                import Foundation
                func exists() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/link")
                    return FileManager.default.fileExists(atPath: url.path)
                }
                func linkText() -> Bool {
                    let fm = FileManager.default
                    let url = URL(fileURLWithPath: "/tmp/link")
                    return fm.fileExists(atPath: url.path) ||
                        (try? fm.destinationOfSymbolicLink(atPath: url.path)) != nil
                }
                func read() throws -> Data? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    if FileManager.default.fileExists(atPath: url.path) { return try Data(contentsOf: url) }
                    return nil
                }
                func shared(_ url: URL) -> Bool {
                    return FileManager.default.fileExists(atPath: url.path) ||
                        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesDifferentURLsCustomMethodsAndMultiKeyReads() throws {
            let config = try #require(makeConfig(nil, "file_url_reachability"))
            let source = #"""
                import Foundation
                struct Manager { func fileExists(atPath: String) -> Bool { false } }
                func custom() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/one")
                    return Manager().fileExists(atPath: url.path) ||
                        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                }
                func different() -> Bool {
                    let one = URL(fileURLWithPath: "/tmp/one")
                    let two = URL(fileURLWithPath: "/tmp/two")
                    return FileManager.default.fileExists(atPath: one.path) ||
                        (try? two.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                }
                func extra() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/one")
                    return FileManager.default.fileExists(atPath: url.path) ||
                        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .nameKey]).isSymbolicLink) == true
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
