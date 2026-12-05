import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

#if os(macOS)
@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct DocumentedErrorExpectationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksEmptyOrLoggingHandlersOnlyForTheConfiguredOperation() throws {
        let path = URL.cwd.appendingPathComponent("PublicErrors.swift")
        let code = """
            import Testing
            import XCTest
            public struct Failed: Error {}
            public func parse() throws {}
            public func coded() throws(Failed) {}
            func verify() {
                XCTAssertThrowsError(try parse()) { _ in }
                XCTAssertThrowsError(try parse()) { err in print(err) }
                XCTAssertThrowsError(try parse()) { XCTAssertTrue($0 is Failed) }
                XCTAssertThrowsError(try coded())
                XCTAssertThrowsError(try coded()) { _ = $0 }
                #expect(throws: (any Error).self) { try parse() }
                #expect(throws: Failed.self) { try parse() }
                #expect(throws: (any Error).self) { try coded() }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        let sdk = URL(fileURLWithPath: sdkPath())
        let developer = sdk.deletingLastPathComponent().deletingLastPathComponent()
        let toolchain = developer.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/host/plugins/testing")
        let pluginArgs = FileManager.default.fileExists(atPath: toolchain.path) ? ["-plugin-path", toolchain.path] : []
        let args = pluginArgs + [
            "-module-name",
            "API",
            "-sdk",
            sdk.filepath,
            "-F",
            developer.appendingPathComponent("Library/Frameworks").filepath,
            "-I",
            developer.appendingPathComponent("usr/lib").filepath,
            path.filepath,
        ]
        let rule = try DocumentedErrorExpectationRule(configuration: [
            "documented_operations": ["API.parse()", "API.coded()"],
        ])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [7, 8, 11, 12])
        #expect(DocumentedErrorExpectationRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
#endif
