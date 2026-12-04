import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileURLContentAccessDateRuleTests {
    #if os(macOS)
        @Test
        func preservesSuppressedAndPropagatedErrorsAndMissingDates() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_url_content_access_date"))
            let source = #"""
                import Foundation
                func logged() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var result: AnyObject? = nil
                    _ = try? (url as NSURL).getResourceValue(&result, forKey: .contentAccessDateKey)
                    return result as? Date
                }
                func throwing() throws -> Date? {
                    let url = FileManager.default.temporaryDirectory
                    var result: AnyObject?
                    try (url as Foundation.NSURL).getResourceValue(&result, forKey: .contentAccessDateKey)
                    return result as? Date
                }
                func reconstructed() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var result: AnyObject?
                    try? NSURL(fileURLWithPath: url.path).getResourceValue(&result, forKey: .contentAccessDateKey)
                    return result as? Date
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [5, 11, 17])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func preservesOtherDatesPreciseTimestampsAndObservableOutput() throws {
            let config = try #require(makeConfig(nil, "file_url_content_access_date"))
            let source = #"""
                import Foundation
                import Darwin
                func precise(_ item: stat) -> timespec { item.st_atimespec }
                func other() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var raw: AnyObject?
                    try? (url as NSURL).getResourceValue(&raw, forKey: .attributeModificationDateKey)
                    return raw as? Date
                }
                func observed() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var raw: AnyObject?
                    defer { print(raw as Any) }
                    try? (url as NSURL).getResourceValue(&raw, forKey: .contentAccessDateKey)
                    return raw as? Date
                }
                func propagatedCopy() throws -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example", isDirectory: true)
                    var raw: AnyObject?
                    try NSURL(fileURLWithPath: url.path).getResourceValue(&raw, forKey: .contentAccessDateKey)
                    return raw as? Date
                }
                func input(_ url: URL) -> Date? {
                    var raw: AnyObject?
                    try? (url as NSURL).getResourceValue(&raw, forKey: .contentAccessDateKey)
                    return raw as? Date
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesContextualFoundationOverloadsAndInitialValues() throws {
            let config = try #require(makeConfig(nil, "file_url_content_access_date"))
            let source = #"""
                import Foundation
                extension URL {
                    func resourceValues(forKeys: [URLResourceKey]) throws -> URLResourceValues { URLResourceValues() }
                }
                func overloaded() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var raw: AnyObject?
                    try? (url as NSURL).getResourceValue(&raw, forKey: .contentAccessDateKey)
                    return raw as? Date
                }
                func initial() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    var raw: AnyObject? = Date() as NSDate
                    try? (url as NSURL).getResourceValue(&raw, forKey: .contentAccessDateKey)
                    return raw as? Date
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
