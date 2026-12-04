import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct StandardFileHandlesRuleTests {
    @Test
    func keepsOwnershipEscapingHandlesAndCustomMethods() throws {
        let config = try #require(makeConfig(["severity": "error"], "standard_file_handles"))
        let source = #"""
            import Foundation
            extension FileHandle { func write(_ value: String) {} }
            func use(_ data: Data, flag: Bool) throws {
                try FileHandle(fileDescriptor: 1).write(contentsOf: data)
                Foundation.FileHandle(fileDescriptor: 2, closeOnDealloc: false).write(data)
                _ = FileHandle(fileDescriptor: 0).availableData
                FileHandle(fileDescriptor: 2, closeOnDealloc: true).write(data)
                FileHandle(fileDescriptor: 2, closeOnDealloc: flag).write(data)
                FileHandle(fileDescriptor: 1).write("custom")
                let stored = FileHandle(fileDescriptor: 2)
                stored.write(data)
                let delayed = FileHandle(fileDescriptor: 1).write(contentsOf:) as (Data) throws -> Void
                try delayed(data)
                _ = FileHandle(fileDescriptor: 1).availableData
                FileHandle(fileDescriptor: 2).closeFile()
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    #if canImport(Darwin)
    @Test
    func resolvesTheStandardPOSIXConstants() throws {
        let config = try #require(makeConfig(nil, "standard_file_handles"))
        let source = #"""
            import Darwin
            import Foundation
            func output(_ data: Data) {
                FileHandle(fileDescriptor: STDOUT_FILENO).write(data)
                Foundation.FileHandle(fileDescriptor: Darwin.STDERR_FILENO).write(data)
                FileHandle(fileDescriptor: 8 + STDOUT_FILENO).write(data)
            }
            func shadow(_ STDOUT_FILENO: Int32, _ data: Data) {
                FileHandle(fileDescriptor: STDOUT_FILENO).write(data)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5])
    }
    #endif
}
