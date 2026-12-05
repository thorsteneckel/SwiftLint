import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct TolerantFoundationIntegerParsingTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesTheSourceAPIAndFailureContract() throws {
        let path = URL.cwd.appending(path: "Numbers.swift")
        let code = """
            import Foundation
            func strict(_ text: NSString) -> Int? { text.integerValue }
            func count(_ value: String) throws -> Int { return (value as NSString).integerValue }
            func compatible(_ text: NSString) -> Int { text.integerValue }
            func legacy(_ text: NSString) -> Int? { text.integerValue }
            func parsed(_ input: String) -> Int? { Int(input) }
            struct Local { let integerValue: Int }
            func shadow(_ value: Local) -> Int? { value.integerValue }
            func nested(_ input: NSString) -> Int? { { input.integerValue }() }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let names = ["App.strict(_:)", "App.count(_:)", "App.compatible(_:)", "App.shadow(_:)", "App.nested(_:)"]
        let rule = try TolerantFoundationIntegerParsingRule(configuration: ["parser_functions": names])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2, 3])
    }

    @Test
    func distinguishesZeroPrefixesAndRangeOverflow() {
        func foundationInteger(_ value: String) -> Int {
            (value as NSString).integerValue  // swiftlint:disable:this legacy_objc_type
        }
        #expect(foundationInteger("invalid") == 0)
        #expect(Int("invalid") == nil)
        #expect(Int("0") == 0)
        #expect(foundationInteger("12ms") == 12)
        #expect(Int("12ms") == nil)
        #expect(Int(" 12 ") == nil)
        #expect(Int(String(repeating: "9", count: 40)) == nil)
    }
}
