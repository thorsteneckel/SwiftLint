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

    @Test(.enabled(if: !Request.disableSourceKit))
    func followsStableAliasesAndPreservesNilExclusions() throws {
        let path = URL.cwd.appending(path: "Aliases.swift")
        let code = Self.aliasFixture
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let violations = InconsistentOptionalConditionRule().validate(file: file, compilerArguments: args)
        #expect(violations.compactMap(\.location.line) == [5, 9, 14, 52, 71])
    }

    private static let aliasFixture = """
            struct Detail { let verified: Bool }
            struct User { let active: Bool; let detail: Detail }
            func unsafeAnd(_ input: User?) -> Bool {
                let u = input
                return u?.active != true && u!.detail.verified
            }
            func unsafeOr(_ input: User?) -> Bool {
                let u = input
                return u?.active == true || u!.detail.verified
            }
            func chain(_ input: User?) -> Bool {
                let u = input
                let v = u
                return v?.active != true && v!.detail.verified
            }
            func safeAnd(_ input: User?) -> Bool {
                let u = input
                return u?.active == true && u!.detail.verified
            }
            func safeOr(_ input: User?) -> Bool {
                let u = input
                return u?.active != true || u!.detail.verified
            }
            func guardedAlias(_ input: User?) -> Bool {
                let u = input
                guard u != nil else { return false }
                return u?.active == true || u!.detail.verified
            }
            func guardedSource(_ input: User?) -> Bool {
                guard input != nil else { return false }
                let u = input
                return u?.active == true || u!.detail.verified
            }
            func different(_ input: User?, _ other: User?) -> Bool {
                let u = input
                return u?.active != true && other!.detail.verified
            }
            func some(_ input: User?) -> Bool {
                let u = Optional.some(User(active: true, detail: Detail(verified: true)))
                return u?.active != true && u!.detail.verified
            }
            func promoted(_ input: User?) -> Bool {
                let u: User?? = input
                return u??.active != true && u!!.detail.verified
            }
            struct Holder { var input: User? { nil } }
            func volatile(_ holder: Holder) -> Bool {
                return holder.input?.active != true && holder.input!.detail.verified
            }
            func localNil() -> Bool {
                let u: User? = nil
                return u?.active != true && u!.detail.verified
            }
            func unreachable() -> Bool {
                return true
                let u: User? = nil
                return u?.active != true && u!.detail.verified
            }
            func guardedFalse() -> Bool {
                guard false else { return true }
                let u: User? = nil
                return u?.active != true && u!.detail.verified
            }
            func bothReturn(_ flag: Bool) -> Bool {
                if flag { return true } else { return false }
                let u: User? = nil
                return u?.active != true && u!.detail.verified
            }
            func escaped(_ input: User?) -> Bool {
                let `class` = input
                return `class`?.active != true && `class`!.detail.verified
            }
            func shadow(_ input: User?) -> Bool {
                let u = input
                return { (u: User?) in u?.active != true && u!.detail.verified }(nil)
            }
            """

    @Test(.enabled(if: !Request.disableSourceKit))
    func ignoresCustomComparisonOperators() throws {
        let path = URL.cwd.appending(path: "CustomComparison.swift")
        let code = """
            struct User { let active: Bool; let verified: Bool }
            func != (lhs: Bool?, rhs: Bool) -> Bool { false }
            func check(_ input: User?) -> Bool {
                let u = input
                return u?.active != true && u!.verified
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        #expect(InconsistentOptionalConditionRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
