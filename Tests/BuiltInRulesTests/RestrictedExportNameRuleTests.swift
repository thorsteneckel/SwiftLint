import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RestrictedExportNameRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksEffectiveVisibilityAndCrossFileWitnesses() throws {
        let fileURL = URL.cwd.appending(path: "NewAPI.swift")
        let otherURL = URL.cwd.appending(path: "ExistingAPI.swift")
        let code = """
            public struct Client { public func reserved() {} }
            struct Hidden { public func reserved() {} }
            public struct Witness { public func reserved() {} }
            public extension External { func reserved() {} }
            """
        let other = """
            public protocol Contract { func reserved() }
            public struct External {}
            extension Witness: Contract {}
            """
        try code.write(to: fileURL, atomically: true, encoding: .utf8)
        try other.write(to: otherURL, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: fileURL, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), fileURL.filepath, otherURL.filepath]
        let rule = try RestrictedExportNameRule(configuration: ["names": ["App.reserved": "Client API collision"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [1, 4])
    }
}
