import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct BlockingCooperativeCallRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func followsTheActiveActorAndClosureInsteadOfTheOuterDeclaration() throws {
        let path = URL.cwd.appending(path: "Blocking.swift")
        let code = """
            import Foundation
            @MainActor struct Display {
                func reload(_ file: URL) throws { _ = try Data(contentsOf: file) }
                nonisolated func independent(_ file: URL) throws { _ = try Data(contentsOf: file) }
            }
            func work(_ file: URL) async throws {
                _ = try Data(contentsOf: file)
                _ = Task.detached { _ = try? Data(contentsOf: file) }
                DispatchQueue.global().async { _ = try? Data(contentsOf: file) }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let arguments = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = BlockingCooperativeCallRule()
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [3, 7, 8])
    }
}
