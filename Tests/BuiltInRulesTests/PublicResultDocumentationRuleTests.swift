import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct PublicResultDocumentationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksCanonicalTypesAndRenderingsOfDocumentedOverloads() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            public typealias Empty = Void
            public typealias Value = Int
            public typealias Stop = Never
            public struct Client {
                /// Looks up a name.
                public func lookup(_ name: String) -> Value { 4 }
                /// - Returns: The value at the offset.
                public func lookup(_ index: Int) -> Value { index }
                /** - Returns: A new value. */
                public func reset() -> Empty {}
                /// Stops the process.
                public func stop() -> Stop { fatalError() }
                /// Returns a handler.
                public func handler() -> () -> Void { {} }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        var args = [path.filepath, "-module-name", "Docs"]
        let sdk = sdkPath()
        if !sdk.isEmpty {
            args += ["-sdk", sdk]
        }
        let shared = try PublicResultDocumentationRule(configuration: [
            "shared_overload_families": ["Docs.Client.lookup(_:)"],
        ])
        #expect(shared.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [10, 14])
        #expect(PublicResultDocumentationRule().validate(file: file, compilerArguments: args)
            .compactMap(\.location.line) == [6, 10, 14])
    }
}
