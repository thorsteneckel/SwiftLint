import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileURLContentModificationDateRuleTests {
    #if os(macOS)
        @Test
        func handlesOptionalDateReadsAndLocalAttributeBindings() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_url_content_modification_date"))
            let source = #"""
                import Foundation
                func direct() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
                }
                func chained() -> Date? {
                    let base = URL(fileURLWithPath: "/tmp")
                    let url = base.appendingPathComponent("example")
                    return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
                }
                func saved() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                    return attributes?[.modificationDate] as? Date
                }
                func compare() {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    if let day = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate])
                        as? Date { print(day) }
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 9, 13, 18])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func preservesRawTimestampsBirthDatesCachedValuesAndErrors() throws {
            let config = try #require(makeConfig(nil, "file_url_content_modification_date"))
            let source = #"""
                import Darwin
                import Foundation
                func raw(_ details: stat) -> timespec { details.st_mtimespec }
                func metadata() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return try? FileManager.default.attributesOfItem(atPath: url.path)[.creationDate] as? Date
                }
                func throwing() throws -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    return try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
                }
                func cached(_ url: URL) -> Date? {
                    return try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
                }
                func reused() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/leaf")
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    print(attrs?[.size] as Any)
                    return attrs?[.modificationDate] as? Date
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func checksOriginalAndReplacementMembers() throws {
            let config = try #require(makeConfig(nil, "file_url_content_modification_date"))
            let source = #"""
                import Foundation
                struct Manager {
                    func attributesOfItem(atPath: String) throws -> [FileAttributeKey: Any] { [:] }
                }
                func custom() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return try? Manager().attributesOfItem(atPath: url.path)[.modificationDate] as? Date
                }
                extension URL {
                    func resourceValues(forKeys: [URLResourceKey]) throws -> URLResourceValues { URLResourceValues() }
                }
                func overload() -> Date? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
