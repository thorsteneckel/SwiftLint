import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct InexactIntegerMetricRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyDesignatedExactArguments() throws {
        let path = URL.cwd.appending(path: "Metrics.swift")
        let code = """
            func record(count: Float, duration: Float = 0) {}
            let missing: Int64 = 16_777_217
            record(count: Float(missing))
            record(count: Float(16_777_218), duration: Float(16_777_217))
            record(count: 16_777_217)
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let sdk = sdkPath()
        let args = ["-module-name", "Fixture", path.filepath] + (sdk.isEmpty ? [] : ["-sdk", sdk])
        let slot = ["function": "Fixture.record(count:duration:)", "label": "count"]
        let rule = try InexactIntegerMetricRule(configuration: ["exact_arguments": [slot]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [3])
        #expect(InexactIntegerMetricRule().validate(file: file, compilerArguments: args).isEmpty)
    }
}
