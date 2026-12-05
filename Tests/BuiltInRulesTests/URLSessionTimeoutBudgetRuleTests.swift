import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct URLSessionTimeoutBudgetRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func appliesTheBudgetsForTheOwningClient() throws {
        let path = URL.cwd.appending(path: "Clients.swift")
        let code = """
            import Foundation
            #if canImport(FoundationNetworking)
            import FoundationNetworking
            #endif
            struct Search {
                func configure(_ value: URLSessionConfiguration) {
                    let minutes: TimeInterval = 2
                    value.timeoutIntervalForRequest = minutes * 60
                    value.timeoutIntervalForResource = 120
                }
            }
            extension Search {
                func transfer(_ resource: URLSessionConfiguration) { resource.timeoutIntervalForResource = 121 }
            }
            struct Download {
                func configure(_ value: URLSessionConfiguration) { value.timeoutIntervalForResource = 3600 }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let config: [String: Any] = [
            "client_budgets": [
                ["client": "App.Search", "request_idle_seconds": 30, "resource_seconds": 120],
                ["client": "App.Download", "resource_seconds": 3600],
            ],
        ]
        let rule = try URLSessionTimeoutBudgetRule(configuration: config)
        let arguments = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let results = rule.validate(file: file, compilerArguments: arguments)
        #expect(results.compactMap(\.location.line) == [8, 13])
        #expect(URLSessionTimeoutBudgetRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }

    @Test
    func rejectsInvalidAndAmbiguousBudgets() {
        let good: [String: Any] = ["client": "App.Client", "resource_seconds": 30]
        let invalid: [[[String: Any]]] = [
            [good, good],
            [["client": "App.Client"]],
            [["client": "Client", "resource_seconds": 15]],
            [["client": "App.Client", "request_idle_seconds": 0]],
            [["client": "App.Client", "unknown": 10]],
        ]
        for entries in invalid {
            #expect(throws: SwiftLintCore.Issue.self) {
                try URLSessionTimeoutBudgetRule(configuration: ["client_budgets": entries])
            }
        }
    }
}
