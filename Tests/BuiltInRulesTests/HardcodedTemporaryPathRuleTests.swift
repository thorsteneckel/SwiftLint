import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct HardcodedTemporaryPathRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksPathsOnlyAtFoundationFileOperations() throws {
        let code = """
            import Foundation
            struct Archive { func removeItem(atPath: String) {} }
            func inspect(_ manager: FileManager, _ payload: Data, _ supplied: URL, _ archive: Archive) throws {
                let root = URL(fileURLWithPath: "/tmp", isDirectory: true)
                let file = root.appendingPathComponent("payload")
                try payload.write(to: file)
                _ = manager.fileExists(atPath: "/var/tmp/name")
                _ = manager.fileExists(atPath: "/tmp/contract")
                archive.removeItem(atPath: "/tmp/name")
                try payload.write(to: supplied)
                _ = manager.fileExists(atPath: "/tmp-other/name")
                _ = manager.fileExists(atPath: "/tmp/../other")
                try manager.removeItem(at: manager.temporaryDirectory.appendingPathComponent("payload"))
            }
            """
        let rule = try HardcodedTemporaryPathRule(configuration: ["allowed_paths": ["/tmp/contract"]])
        for directory in ["Sources", "Tests"] {
            let folder = URL.cwd.appending(path: directory, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let path = folder.appending(path: "Example.swift")
            try code.write(to: path, atomically: true, encoding: .utf8)
            let file = try #require(SwiftLintFile(path: path, isTestFile: true))
            let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
            let lines = rule.validate(file: file, compilerArguments: args).compactMap(\.location.line)
            #expect(lines == (directory == "Tests" ? [] : [6, 7]))
        }
    }
}
