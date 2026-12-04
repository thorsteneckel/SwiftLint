#if compiler(>=6.2) && os(macOS)
import Foundation
import SourceKittenFramework
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules
@testable import SwiftLintCore

struct MutableTaskLocalDefaultRuleTests {
    @Test(.sourceKitRequestsWithoutRule)
    func respectsDefaultMainActorIsolationInBothLanguageModes() throws {
        let source = """
            final class State: @unchecked Sendable { var count = 0 }
            enum Context { @TaskLocal static var value = State() }
            """
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("swift")
        defer { try? FileManager.default.removeItem(at: url) }
        try source.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url))
        let arguments = ["-sdk", sdkPath(), url.filepath]
        let rule = MutableTaskLocalDefaultRule()
        for version in ["5", "6"] {
            let inputs = arguments + ["-swift-version", version]
            #expect(rule.validate(file: file, compilerArguments: inputs).count == 1)
            let isolated = inputs + ["-default-isolation", "MainActor", "-suppress-warnings"]
            #expect(rule.validate(file: file, compilerArguments: isolated).isEmpty)
        }
    }
}
#endif
