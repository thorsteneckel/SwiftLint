#if canImport(Darwin)
import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ShippingDebugTrapRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func resolvesOnlyTrapsCompiledIntoTheProduct() throws {
        let path = URL.cwd.appending(path: "Product.swift")
        let code = """
            import Darwin
            func inspect(_ other: pid_t) {
            #if DEBUG
                _ = Darwin.raise(SIGTRAP)
            #else
                let signal = Darwin.SIGTRAP
                _ = raise(signal)
                _ = kill(getpid(), signal)
                _ = kill(other, signal)
                _ = raise(SIGTERM)
            #endif
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try ShippingDebugTrapRule(configuration: ["shipping_modules": ["App"]])
        let findings = rule.validate(file: file, compilerArguments: args + ["-O"])
        #expect(findings.compactMap(\.location.line) == [7, 8])
        #expect(findings.allSatisfy { $0.reason.contains("App -O in #else") })
        #expect(rule.validate(file: file, compilerArguments: args + ["-O", "-DDEBUG"]).isEmpty)
        #expect(rule.validate(file: file, compilerArguments: args + ["-Onone"]).isEmpty)
        let clangDebug = args + ["-Osize", "-Xcc", "-DDEBUG"]
        #expect(rule.validate(file: file, compilerArguments: clangDebug).count == 2)
        let explicit = try ShippingDebugTrapRule(configuration: [
            "shipping_modules": ["App"],
            "shipping_conditions": ["PRODUCTION"],
        ])
        #expect(explicit.validate(file: file, compilerArguments: args + ["-D", "PRODUCTION"]).count == 2)
    }
}
#endif
