import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RestrictedCatchScopeRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesBroadRecoveryFromPropagationAndTypedThrows() throws {
        let path = URL.cwd.appending(path: "Reader.swift")
        let code = """
            enum ReadError: Error { case missing }
            func read() throws {}
            func typed() throws(ReadError) {}
            func work() throws {
                do { try read() } catch { print(error) }
                do { try typed() } catch { print(error) }
                do { try read() } catch { throw error }
                do { try read() } catch {
                    guard let expected = error as? ReadError else { throw error }
                    print(expected)
                }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let policy: [String: Any] = ["function": "Fixture.work()", "error_types": ["Fixture.ReadError"]]
        let rule = try RestrictedCatchScopeRule(configuration: ["handlers": [policy]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5])
    }
}
