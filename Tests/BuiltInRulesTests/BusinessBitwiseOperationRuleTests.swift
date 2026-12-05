import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct BusinessBitwiseOperationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func exemptsOptionSetsDeclaredInAnotherFile() throws {
        let path = URL.cwd.appending(path: "Policy.swift")
        let other = URL.cwd.appending(path: "Flags.swift")
        let code = """
            struct Checkout {
                func discount(_ value: UInt) -> UInt { value & 7 }
            }
            struct Flags {
                let rawValue: UInt
                func lower(_ value: UInt) -> UInt { value & 7 }
            }
            func decode(_ value: UInt) -> UInt { value & 7 }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        try "extension Flags: OptionSet {}".write(to: other, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath, other.filepath]
        let rule = try BusinessBitwiseOperationRule(configuration: [
            "business_functions": ["App.Checkout.discount(_:)", "App.Flags.lower(_:)"],
        ])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2])
        #expect(BusinessBitwiseOperationRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
