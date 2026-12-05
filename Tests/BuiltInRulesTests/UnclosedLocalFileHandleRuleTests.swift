import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct UnclosedLocalFileHandleRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksNormalEarlyAndThrowingPathsWhileRespectingOwnershipTransfer() throws {
        let path = URL.cwd.appending(path: "Handles.swift")
        let code = """
            import Foundation
            func read(_ url: URL, early: Bool) throws {
                let first = try FileHandle(forReadingFrom: url)
                if early { return }
                try first.close()
            }
            func inspect(_ url: URL) throws {
                let second = try FileHandle(forReadingFrom: url)
                _ = try second.readToEnd()
                try second.close()
            }
            func safe(_ url: URL) throws {
                let third = try FileHandle(forReadingFrom: url)
                let alias = third
                defer { try? alias.close() }
                _ = try alias.readToEnd()
            }
            func transfer(_ url: URL) throws -> FileHandle {
                let fourth = try FileHandle(forUpdating: url)
                return fourth
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = UnclosedLocalFileHandleRule()
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [3, 8])
    }
}
