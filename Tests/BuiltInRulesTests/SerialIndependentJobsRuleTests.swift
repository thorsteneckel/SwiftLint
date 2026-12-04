import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct SerialIndependentJobsRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyTheConfiguredBatchAndItsIndependentLeafOperation() throws {
        let path = URL.cwd.appending(path: "Batch.swift")
        let code = """
            struct Client {
                func upload(_ item: Int) async throws {}
                func upload(_ item: String) {}
                func sendAll(_ items: [Int]) async throws {
                    for item in items { try await self.upload(item) }
                    for _ in items { try await self.upload(0) }
                    for item in items where item > 0 { try await self.upload(item) }
                }
                func sendAll(_ items: [String]) async {
                    for item in items { await upload(item) }
                }
                func sendInOrder(_ items: [Int]) async throws {
                    for item in items { try await upload(item) }
                }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try SerialIndependentJobsRule(configuration: [
            "independent_batches": ["App.Client.sendAll(_:)": ["App.Client.upload(_:)": 4]],
        ])
        let findings = rule.validate(file: file, compilerArguments: args)
        #expect(findings.compactMap(\.location.line) == [5])
        #expect(findings.first?.reason.contains("up to 4") == true)
        #expect(SerialIndependentJobsRule().validate(file: file, compilerArguments: args).isEmpty)
    }

    @Test
    func rejectsLimitsThatCannotDescribeIndependentConcurrentWork() {
        for limit in [0, 1, -3] {
            #expect(throws: SwiftLintCore.Issue.self) {
                try SerialIndependentJobsRule(configuration: [
                    "independent_batches": ["App.all(_:)": ["App.submit(_:)": limit]],
                ])
            }
        }
    }
}
