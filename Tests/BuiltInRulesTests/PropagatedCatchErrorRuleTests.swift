import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PropagatedCatchErrorRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheFinalBindingAndCompilesTheRemainingHandlers() throws {
        let path = URL.cwd.appending(path: "Propagate.swift")
        let code = """
            enum Domain: Error { case absent, invalid }
            func perform(_ body: () throws -> Void) throws {
                do { try body() } catch Domain.absent {} catch { throw error }
                do { try body() } catch let failure { throw failure }
                do { try body() } catch Domain.absent {} catch { throw Domain.invalid }
                do { try body() } catch Domain.absent {} catch { print(error); throw error }
                do { try body() } catch { throw error }
                do { try body() } catch let failure where failure is Domain { throw failure }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let arguments = ["-module-name", "App", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let rule = PropagatedCatchErrorRule()
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [3, 4])
    }
}
