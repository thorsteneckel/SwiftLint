import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileURLSymbolicLinkCheckRuleTests {
    #if os(macOS)
        @Test
        func preservesBooleanAndOptionalAttributeComparisons() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_url_symbolic_link_check"))
            let source = #"""
                import Foundation
                func checked() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                func optional() -> Bool? {
                    let root = URL(fileURLWithPath: "/tmp")
                    let url = root.appendingPathComponent("leaf")
                    return try? (FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                func saved() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    let kind = try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
                    return kind == .typeSymbolicLink
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 10, 15])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func checksDirectConditionsAndInitializerExpressions() throws {
            let config = try #require(makeConfig(nil, "file_url_symbolic_link_check"))
            let source = #"""
                import Foundation
                func checked() {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    if (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink { print("matched") }
                }
                func bound() {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let matches = (try? FileManager.default.attributesOfItem(atPath: url.path)[.type]
                        as? FileAttributeType) == .typeSymbolicLink
                    print(matches)
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 9])
        }

        @Test
        func preservesSharedURLsOtherAttributesAndErrorContracts() throws {
            let config = try #require(makeConfig(nil, "file_url_symbolic_link_check"))
            let source = #"""
                import Foundation
                func shared(_ url: URL) -> Bool {
                    return (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                func errors() throws -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return try (FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                func another() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeRegular
                }
                func cached() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    _ = try? url.resourceValues(forKeys: [.isSymbolicLinkKey])
                    return (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                func shadowed(_ input: URL?) {
                    let url = URL(fileURLWithPath: "/tmp")
                    if let url = input,
                       (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                       == .typeSymbolicLink { print("matched") }
                    _ = url
                }
                func metadata() -> [FileAttributeKey: Any]? {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return try? FileManager.default.attributesOfItem(atPath: url.path)
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func checksOriginalAndReplacementOverloadResolution() throws {
            let config = try #require(makeConfig(nil, "file_url_symbolic_link_check"))
            let source = #"""
                import Foundation
                extension URL {
                    func resourceValues(forKeys: [URLResourceKey]) throws -> URLResourceValues { URLResourceValues() }
                }
                func overloaded() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                struct Manager {
                    func attributesOfItem(atPath: String) throws -> [FileAttributeKey: Any] { [:] }
                }
                func custom() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return (try? Manager().attributesOfItem(atPath: url.path)[.type] as? FileAttributeType)
                        == .typeSymbolicLink
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
