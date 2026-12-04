import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct CheckoutSourceDirectoryRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksSourceLocationsWithinCheckoutDependentModules() throws {
        let path = URL.cwd.appending(path: "Checkout.swift")
        let code = """
            import Foundation
            func folders(_ supplied: String) {
                let origin = #fileID
                _ = URL(fileURLWithPath: origin).deletingLastPathComponent()
                _ = (#filePath as NSString).deletingLastPathComponent
                _ = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                _ = (supplied as NSString).deletingLastPathComponent
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "Generate", "-sdk", sdkPath(), path.filepath]
        let rule = try CheckoutSourceDirectoryRule(configuration: ["checkout_modules": ["Generate"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [4, 5])
        #expect(CheckoutSourceDirectoryRule().validate(file: file, compilerArguments: args).isEmpty)
        let mapped = args + ["-file-prefix-map", URL.cwd.filepath + "=/checkout"]
        #expect(rule.validate(file: file, compilerArguments: mapped).isEmpty)
    }
}
