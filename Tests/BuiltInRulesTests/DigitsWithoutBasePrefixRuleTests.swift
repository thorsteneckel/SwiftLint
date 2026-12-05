import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DigitsWithoutBasePrefixRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesFormatWidthsAndDiscardedPrefixes() throws {
        let path = URL.cwd.appending(path: "Digits.swift")
        let code = """
            import Foundation
            func digits(_ n: UInt32, _ wide: UInt64, _ signed: Int32) {
                _ = String(String(format: "0x%x", n).dropFirst(2))
                _ = String(String(format: "0X%X", n).dropFirst(2))
                _ = Swift.String(String(format: "0o%llo", wide).dropFirst(2))
                let fixed: UInt32 = 123
                let alias = fixed
                _ = String(String(format: "%#x", alias).dropFirst(2))
                _ = String(String(format: "%#o", fixed).dropFirst(1))
                let zero: UInt32 = 0
                _ = String(String(format: "%#x", zero).dropFirst(2))
                _ = String(String(format: "%#x", n).dropFirst(2))
                _ = String(String(format: "0x%08x", n).dropFirst(2))
                _ = String(String(format: "0x%x", signed).dropFirst(2))
                _ = String(String(format: "0x%x", wide).dropFirst(2))
                _ = String(String(format: "0x%x", n).dropFirst(1))
                _ = String(format: "0x%x", n).dropFirst(2)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let messages = DigitsWithoutBasePrefixRule().validate(file: file, compilerArguments: args)
        #expect(messages.compactMap(\.location.line) == [3, 4, 5, 8, 9])
    }

    @Test
    func verifiesOutputAtTheIntegerBoundaries() {
        for value in [UInt32.min, 1, 15, 16, UInt32.max] {
            #expect(String(String(format: "0x%x", value).dropFirst(2)) == String(value, radix: 16))
            if value > 0 {
                #expect(String(String(format: "%#o", value).dropFirst(1)) == String(value, radix: 8))
            }
        }
        let zero = UInt32.zero
        #expect(String(String(format: "%#x", zero).dropFirst(2)).isEmpty)
        #expect(String(zero, radix: 16) == "0")
    }
}
