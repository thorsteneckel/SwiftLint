import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileURLDirectoryCheckRuleTests {
    #if os(macOS)
        @Test
        func distinguishesBooleanAndOptionalResults() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_url_directory_check"))
            let source = #"""
                import Foundation
                func checked() -> Bool {
                    let manager = FileManager.default
                    let url = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    return manager.fileExists(atPath: url.path, isDirectory: &flag) && flag.boolValue
                }
                func optional() -> Bool? {
                    var flag: ObjCBool = false
                    let url = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) ? flag.boolValue : nil
                }
                func inline() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var flag: ObjCBool = false
                    return FileManager.default.fileExists(
                        atPath: url.resolvingSymlinksInPath().path, isDirectory: &flag
                    ) ? flag.boolValue : false
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [6, 11, 16])
            #expect(results.allSatisfy { $0.severity == .error })
            #expect(results.contains { $0.reason.contains("nil on failure or an unresolved link") })
            #expect(results.contains { $0.reason.contains("false on failure") })
        }

        @Test
        func checksSeparateExistenceBindingsAndBooleanGuards() throws {
            let config = try #require(makeConfig(nil, "file_url_directory_check"))
            let source = #"""
                import Foundation
                func saved() -> Bool? {
                    let url = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &flag)
                    return exists ? flag.boolValue : nil
                }
                func guarded() -> Bool {
                    let url = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    guard FileManager.default.fileExists(atPath: url.path, isDirectory: &flag) else { return false }
                    return flag.boolValue
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 11])
        }

        @Test
        func preservesSymlinkCachingErrorAndSideEffectContracts() throws {
            let config = try #require(makeConfig(nil, "file_url_directory_check"))
            let source = #"""
                import Foundation
                func raw() -> Bool {
                    let leaf = URL(fileURLWithPath: "/tmp/link-to-directory")
                    var flag: ObjCBool = false
                    return FileManager.default.fileExists(atPath: leaf.path, isDirectory: &flag) && flag.boolValue
                }
                func warmed() -> Bool {
                    let leaf = URL(fileURLWithPath: "/tmp/item").resolvingSymlinksInPath()
                    _ = try? leaf.resourceValues(forKeys: [.isDirectoryKey])
                    var flag: ObjCBool = false
                    return FileManager.default.fileExists(atPath: leaf.path, isDirectory: &flag) && flag.boolValue
                }
                func external(_ url: URL, manager: FileManager) -> Bool {
                    let leaf = url.resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    return manager.fileExists(atPath: leaf.path, isDirectory: &flag) && flag.boolValue
                }
                func otherFallback() -> Bool {
                    let leaf = URL(fileURLWithPath: "/tmp/item").resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    return FileManager.default.fileExists(atPath: leaf.path, isDirectory: &flag) ? flag.boolValue : true
                }
                func observed() -> Bool {
                    var flag: ObjCBool = false
                    defer { print(flag) }
                    let leaf = URL(fileURLWithPath: "/tmp/item").resolvingSymlinksInPath()
                    return FileManager.default.fileExists(atPath: leaf.path, isDirectory: &flag) && flag.boolValue
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func skipsCustomManagersAndContextualOverloads() throws {
            let config = try #require(makeConfig(nil, "file_url_directory_check"))
            let source = #"""
                import Foundation
                struct Manager {
                    func fileExists(atPath: String, isDirectory: inout ObjCBool) -> Bool { false }
                }
                func custom() -> Bool {
                    let leaf = URL(fileURLWithPath: "/tmp/item").resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    return Manager().fileExists(atPath: leaf.path, isDirectory: &flag) && flag.boolValue
                }
                extension URL {
                    func resourceValues(forKeys: [URLResourceKey]) throws -> URLResourceValues { URLResourceValues() }
                }
                func overloaded() -> Bool {
                    let leaf = URL(fileURLWithPath: "/tmp/item").resolvingSymlinksInPath()
                    var flag: ObjCBool = false
                    return FileManager.default.fileExists(atPath: leaf.path, isDirectory: &flag) && flag.boolValue
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
