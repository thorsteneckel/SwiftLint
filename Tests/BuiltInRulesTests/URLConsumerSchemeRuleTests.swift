import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct URLConsumerSchemeRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func distinguishesTheURLAndItsConsumer() throws {
        let path = URL.cwd.appending(path: "Reader.swift")
        let code = """
            import Foundation
            #if canImport(FoundationNetworking)
            import FoundationNetworking
            #endif
            func read(_ url: URL, other: URL) async throws {
                _ = try Data(contentsOf: url)
                if url.isFileURL { _ = try Data(contentsOf: url) }
                let relative = URL(filePath: "notes", relativeTo: other)
                _ = try Data(contentsOf: relative)
                guard other.scheme == "https" else { return }
                _ = try await URLSession.shared.data(from: url)
                guard url.scheme == "https" else { return }
                _ = try await URLSession.shared.data(from: url)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let rule = try URLConsumerSchemeRule(configuration: ["network_schemes": ["https"], "data_schemes": ["file"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [6, 9, 11])
    }
}
