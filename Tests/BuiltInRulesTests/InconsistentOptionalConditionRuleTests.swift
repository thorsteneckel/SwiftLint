import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct InconsistentOptionalConditionRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func followsOnlyTheSameReachableNilPath() throws {
        let path = URL.cwd.appending(path: "Condition.swift")
        let code = """
            struct User { var ok: Bool; func verified() -> Bool { ok } }
            func unsafe(_ user: User?) -> Bool { user?.ok != true && user!.verified() }
            func safe(_ user: User?) -> Bool { user?.ok == true && user!.verified() }
            func guarded(_ user: User?) -> Bool {
                guard user != nil else { return false }
                return user?.ok == true || user!.ok
            }
            func coalesced(_ user: User?) -> Bool { (user?.ok ?? false) || user!.ok }
            func different(_ user: User?, _ other: User?) -> Bool { user?.ok != true && other!.ok }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let violations = InconsistentOptionalConditionRule().validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [2, 8])
    }
}
