import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct RedundantISOUTCNormalizationTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksLiteralNormalizedImmediatelyBeforeParsing() throws {
        let example = Example(code: """
            import Foundation
            func parse(_ dynamic: String) {
                let parser = ISO8601DateFormatter()
                let leapDay = "2024-02-29T11:22:33Z"
                _ = parser.date(from: leapDay.replacingOccurrences(of: "Z", with: "+00:00"))
                _ = parser.date(from: dynamic.replacingOccurrences(of: "Z", with: "+00:00"))
                let invalid = "2023-02-29T11:22:33Z"
                _ = parser.date(from: invalid.replacingOccurrences(of: "Z", with: "+00:00"))
                parser.formatOptions = [.withFullDate]
                _ = parser.date(from: leapDay.replacingOccurrences(of: "Z", with: "+00:00"))
            }
            """)
        let config = try #require(makeConfig(nil, RedundantISOUTCNormalizationRule.identifier))
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [5])
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyConfiguredTimestampSources() throws {
        let path = URL.cwd.appending(path: "Wire.swift")
        let code = """
            import Foundation
            enum Wire {
                static func timestamp() -> String { "2024-02-29T11:22:33.123Z" }
                static func other() -> String { timestamp() }
            }
            func parse() {
                let parser = ISO8601DateFormatter()
                parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let value = Wire.timestamp()
                _ = parser.date(from: value.replacingOccurrences(of: "Z", with: "+00:00"))
                _ = parser.date(from: Wire.other().replacingOccurrences(of: "Z", with: "+00:00"))
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let config = ["rfc3339_input_sources": ["App.Wire.timestamp()"]]
        let rule = try RedundantISOUTCNormalizationRule(configuration: config)
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [10])
        #expect(RedundantISOUTCNormalizationRule().validate(file: file, compilerArguments: args).isEmpty)
    }

    @Test
    func comparesOffsetsAndFractionsOnTheInstalledFoundation() {
        let parser = ISO8601DateFormatter()
        for fraction in ["", ".123"] {
            if !fraction.isEmpty {
                parser.formatOptions.insert(.withFractionalSeconds)
            }
            let time = "2024-02-29T11:22:33" + fraction
            let utc = parser.date(from: time + "Z")
            #expect(utc != nil)
            #expect(utc == parser.date(from: time + "+00:00"))
            #expect(utc == parser.date(from: "2024-02-29T12:22:33" + fraction + "+01:00"))
            #expect(parser.date(from: "invalid") == nil)
        }
    }
}
