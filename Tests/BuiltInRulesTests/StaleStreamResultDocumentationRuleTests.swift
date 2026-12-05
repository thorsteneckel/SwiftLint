import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct StaleStreamResultDocumentationRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesThePublishedResultAndRenderedField() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            /// Returns a stream of positions.
            public func number() -> Int { 0 }
            /// - Returns: An async stream of samples.
            public func boolean() -> Bool { false }
            /// Liefert eine Folge von Messwerten.
            public func clear() {}
            /// - Returns: Ein Stream von Messwerten.
            public func other() -> () {}
            /// Returns the number of items.
            public func count() -> Int { 0 }
            /// - Returns: Whether a stream of updates can be opened.
            public func canOpen() -> Bool { false }
            /// - Parameter source: A stream of events.
            public func reset(source: Int) -> Void {}
            /// Example.
            ///
            /// ```swift
            /// // Returns a stream of events.
            /// ```
            public func example() -> Double { 0 }
            /// - Returns: A stream of records.
            public func records() -> AsyncStream<Int> { fatalError() }
            /// - Returns: A stream of records.
            public func collection() -> [Int] { [] }
            /// - Returns: A stream of records.
            public func string() -> String { "" }
            /// The callback yields samples.
            ///
            /// - Returns: The number processed.
            public func visit(_ callback: (Int) -> Void) -> UInt8 { 0 }
            /// - Returns: A stream of readings.
            internal func helper() -> Int { 0 }
            /// - Returns: A stream of readings.
            public func counter() -> Int16 { 0 }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let messages = StaleStreamResultDocumentationRule().validate(file: file, compilerArguments: args)
        #expect(messages.compactMap(\.location.line) == [2, 4, 6, 8, 34])
    }
}
