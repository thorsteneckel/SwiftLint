import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct EventSourcePollingLoopRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesEventObservationFromBackoffAndWork() throws {
        let path = URL.cwd.appending(path: "Polling.swift")
        let code = """
            struct Source {
                func waiting() -> Bool { false }
                let changes: AsyncStream<Int>
            }
            struct Remote { func waiting() -> Bool { false } }
            func watch(_ source: Source, remote: Remote, delay: UInt64) async throws {
                while source.waiting() { try await Task.sleep(nanoseconds: 10) }
                while source.waiting() { try await Task.sleep(nanoseconds: delay) }
                while remote.waiting() { try await Task.sleep(nanoseconds: 10) }
                while source.waiting() { print("processing"); try await Task.sleep(nanoseconds: 10) }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try EventSourcePollingLoopRule(configuration: [
            "event_sources": ["App.Source.waiting()": "Source.changes"],
        ])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [7])
        #expect(findings.first?.reason.contains("Source.changes") == true)
        #expect(EventSourcePollingLoopRule().validate(file: file, compilerArguments: args).isEmpty)
    }

    @Test
    func newestBufferRetainsTheLastEvent() async {
        let (events, continuation) = AsyncStream<Int>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.yield(1)
        continuation.yield(2)
        continuation.finish()
        var iterator = events.makeAsyncIterator()
        #expect(await iterator.next() == 2)
        #expect(await iterator.next() == nil)
    }
}
