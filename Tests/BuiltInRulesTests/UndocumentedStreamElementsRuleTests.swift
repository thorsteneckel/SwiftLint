import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct UndocumentedStreamElementsRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func verifiesPublishedStreamContracts() throws {
        let path = URL.cwd.appending(path: "Docs.swift")
        let code = """
            public func missing() -> AsyncStream<Int> { fatalError() }
            /// - Returns: An async stream.
            public func generic() -> AsyncThrowingStream<Int, any Error> { fatalError() }
            /// Gibt einen Stream zurück.
            public func leer() -> _Concurrency.AsyncStream<Int> { fatalError() }
            /// Meldet jeden Standort, sobald er verfügbar ist.
            public func standorte() -> AsyncStream<Int> { fatalError() }
            /// - Returns: A stream of audio frames from the microphone.
            public func frames() -> AsyncStream<Int> { fatalError() }
            public func optional() -> AsyncStream<Int>? { nil }
            func outside() -> AsyncStream<Int> { fatalError() }
            struct Internal {
                public func hidden() -> AsyncStream<Int> { fatalError() }
            }
            public protocol Events {
                /// Yields the identifier of each new event.
                func events() -> AsyncStream<Int>
                func undocumentedRequirement() -> AsyncStream<Int>
            }
            public struct Feed: Events {
                public func events() -> AsyncStream<Int> { fatalError() }
                public func undocumentedRequirement() -> AsyncStream<Int> { fatalError() }
            }
            public extension Feed {
                func extra() -> AsyncStream<Int> { fatalError() }
            }
            extension Internal {
                public func hiddenExtension() -> AsyncStream<Int> { fatalError() }
            }
            @_spi(Tests) public func hiddenSPI() -> AsyncStream<Int> { fatalError() }
            #if NO_STREAM_DOCS_FIXTURE
            public func inactive() -> AsyncStream<Int> { fatalError() }
            #endif
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let messages = UndocumentedStreamElementsRule().validate(file: file, compilerArguments: args)
        #expect(messages.compactMap(\.location.line) == [1, 3, 5, 18, 25])
    }
}
