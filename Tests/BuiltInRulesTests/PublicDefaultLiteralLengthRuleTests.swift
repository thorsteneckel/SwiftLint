import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PublicDefaultLiteralLengthRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksVisibleDefaultsAndTheConfiguredLengthUnit() throws {
        let url = URL.cwd.appending(path: "Library.swift")
        let code = """
            public struct Client {
                public func title(_ text: String = "überlang") {}
                public func amount(_ value: Int = -1_000_000) {}
                internal func helper(_ value: Int = 1_000_000) {}
            }
            struct Hidden { public func title(_ text: String = "überlang") {} }
            public extension Client { func emoji(_ text: String = "👩‍💻") {} }
            @_spi(Testing) public func test(_ text: String = "überlang") {}
            public func computed(_ x: String = String(repeating: "abc", count: 8)) {}
            """
        try code.write(to: url, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: url, isTestFile: true))
        let args = ["-module-name", "Published", "-sdk", sdkPath(), url.filepath]
        let bytes = try PublicDefaultLiteralLengthRule(configuration: [
            "library_modules": ["Published"],
            "maximum_source_bytes": 9,
        ])
        #expect(bytes.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2, 3, 7])
        let characters = try PublicDefaultLiteralLengthRule(configuration: [
            "library_modules": ["Published"],
            "maximum_source_characters": 9,
        ])
        #expect(characters.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [2, 3])
    }
}
