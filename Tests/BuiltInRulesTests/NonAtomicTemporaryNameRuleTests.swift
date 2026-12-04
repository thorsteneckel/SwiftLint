#if canImport(Darwin)
import Darwin
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct NonAtomicTemporaryNameRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheSystemFunctionInExecutableEntryPoints() throws {
        let path = URL.cwd.appending(path: "Tool.swift")
        let code = """
            import Darwin
            @main struct Tool {
                static func main() {
                    var template = Array("fileXXXXXX".utf8CString)
                    _ = Darwin.mktemp(&template)
                    _ = Darwin.mkstemp(&template)
                    _ = Darwin.mkdtemp(&template)
                }
            }
            func inspect(_ mktemp: (String) -> String) { _ = mktemp("fixture") }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-parse-as-library", "-sdk", sdkPath(), path.filepath]
        #expect(NonAtomicTemporaryNameRule().validate(file: file, compilerArguments: args).compactMap(\.location.line)
                == [5])
    }

    @Test
    func exclusiveCreationReturnsAnOpenFile() throws {
        let template = URL.cwd.appending(path: "example.XXXXXX")
        var name = Array(template.filepath.utf8CString)
        let descriptor = mkstemp(&name)
        try #require(descriptor >= 0)
        defer { close(descriptor) }
        var status = stat()
        #expect(fstat(descriptor, &status) == 0)
        #expect(status.st_nlink == 1)
        #expect(status.st_mode & 0o077 == 0)
    }
}
#endif
