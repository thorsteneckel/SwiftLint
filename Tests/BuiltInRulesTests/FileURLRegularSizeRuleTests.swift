import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FileURLRegularSizeRuleTests {
    #if os(macOS)
        @Test
        func preservesOptionalLogicalSizeForGuardAndTernaryChecks() throws {
            let config = try #require(makeConfig(["severity": "error"], "file_url_regular_size"))
            let source = #"""
                import Foundation
                func saved() -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    guard (attrs?[.type] as? FileAttributeType) == .typeRegular else { return nil }
                    return attrs?[.size] as? Int
                }
                func bound() -> Swift.Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    guard let info = try? FileManager.default.attributesOfItem(atPath: url.path),
                          info[.type] as? FileAttributeType == .typeRegular else { return nil }
                    return info[.size] as? Int
                }
                func conditional() -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let info = try? FileManager.default.attributesOfItem(atPath: url.path)
                    return info?[.type] as? FileAttributeType == .typeRegular ? info?[.size] as? Int : nil
                }
                """#
            let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
            #expect(results.compactMap(\.location.line).sorted() == [4, 10, 16])
            #expect(results.allSatisfy { $0.severity == .error })
        }

        @Test
        func preservesDirectoriesAllocatedSizesZeroFallbacksAndDescriptorIdentity() throws {
            let config = try #require(makeConfig(nil, "file_url_regular_size"))
            let source = #"""
                import Darwin
                import Foundation
                func descriptor(_ file: stat) -> off_t { file.st_size }
                func allocated(_ url: URL) throws -> Int? {
                    try url.resourceValues(forKeys: [.fileAllocatedSizeKey]).fileAllocatedSize
                }
                func unrestricted() -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    return try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
                }
                func zero() -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    guard attrs?[.type] as? FileAttributeType == .typeRegular else { return 0 }
                    return attrs?[.size] as? Int
                }
                func outerOptional() -> Int?? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    guard attrs?[.type] as? FileAttributeType == .typeRegular else { return nil }
                    return attrs?[.size] as? Int
                }
                func directories() -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    guard attrs?[.type] as? FileAttributeType == .typeDirectory else { return nil }
                    return attrs?[.size] as? Int
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }

        @Test
        func preservesPropagatedErrorsAndReplacementOverloads() throws {
            let config = try #require(makeConfig(nil, "file_url_regular_size"))
            let source = #"""
                import Foundation
                func thrown() throws -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
                    guard attrs[.type] as? FileAttributeType == .typeRegular else { return nil }
                    return attrs[.size] as? Int
                }
                extension URL {
                    func resourceValues(forKeys: [URLResourceKey]) throws -> URLResourceValues { URLResourceValues() }
                }
                func overload() -> Int? {
                    let url = URL(fileURLWithPath: "/tmp/example")
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    guard attrs?[.type] as? FileAttributeType == .typeRegular else { return nil }
                    return attrs?[.size] as? Int
                }
                """#
            #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
        }
    #endif
}
