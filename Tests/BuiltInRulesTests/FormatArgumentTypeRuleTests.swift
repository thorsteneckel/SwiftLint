import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct FormatArgumentTypeRuleTests {
    @Test
    func checksPromotionsPositionsAndStars() throws {
        let config = try #require(makeConfig(["severity": "error"], "format_argument_type"))
        let source = #"""
            import Foundation
            typealias Width = Int32
            func check(_ octet: UInt8, _ width: Width, _ text: String, _ amount: Double, _ value: CVarArg) {
                _ = String(format: "%3$*1$.*2$f", locale: Locale.current, arguments: [width, width, amount])
                _ = String(format: "%1$d %1$d", text)
                _ = String(format: "%@ %g", arguments: [amount, text])
                _ = String(format: "%3$*1$.*2$f", width, amount, amount)
                _ = String(format: "%hhu %c %d", octet, octet, true)
                _ = String(format: "%lld", Int32(1))
                _ = String(format: "%f", Float(2))
                _ = String(format: "%d", arguments: [value])
                _ = String(format: "%#@items@", width)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [5, 6, 6, 7, 9])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func respectsPointerPointeesObjectsAndOverloads() throws {
        let config = try #require(makeConfig(nil, "format_argument_type"))
        let source = #"""
            import Foundation
            func check(_ chars: UnsafePointer<CChar>, _ units: UnsafePointer<UInt16>, _ object: NSString) {
                _ = String(format: "%s %S %p %@", chars, units, chars, object)
                _ = String(format: "%S", chars)
                _ = String(format: "%s", object)
                _ = String(format: "%d", object)
            }
            extension String {
                init(format: String, _ value: Bool) { self = format }
            }
            let custom = String(format: "%@", true)
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6])
    }

    @Test
    func derivesNativeIntegerWidthsFromTheCompileTarget() throws {
        let format = try #require(FoundationFormatString("%d %ld %zd %lld"))
        let arm = FoundationFormatArgumentTypes(compilerArguments: ["-target", "arm64-apple-macosx14.0"])
        let watch = FoundationFormatArgumentTypes(compilerArguments: ["-target", "arm64_32-apple-watchos9.0"])
        let win = FoundationFormatArgumentTypes(compilerArguments: ["-target", "x86_64-unknown-windows-msvc"])
        let unknown = FoundationFormatArgumentTypes(compilerArguments: [])
        #expect(arm.isIncompatible("Swift.Int", with: format.arguments[0]))
        #expect(!watch.isIncompatible("Swift.Int", with: format.arguments[0]))
        #expect(!win.isIncompatible("Swift.Int64", with: format.arguments[1]))
        #expect(!win.isIncompatible("Swift.Int32", with: format.arguments[1]))
        #expect(!win.isIncompatible("Swift.Int64", with: format.arguments[2]))
        #expect(!unknown.isIncompatible("Swift.Int32", with: format.arguments[1]))
        #expect(watch.isIncompatible("Swift.Int", with: format.arguments[3]))
    }
}
