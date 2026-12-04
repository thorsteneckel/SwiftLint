import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct TransportUTCTimeZoneRuleTests {
#if os(macOS)
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksFixedUTCOnlyWhenThePropertyIsAvailable() throws {
        let path = URL.cwd.appending(path: "Wire.swift")
        let code = """
            import Foundation
            func parse(_ text: String) {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                _ = formatter.date(from: text)
                _ = formatter.date(from: text)
                formatter.timeZone = TimeZone(identifier: "Europe/London")
                _ = formatter.date(from: text)
                formatter.timeZone = TimeZone(abbreviation: "UTC")
                _ = formatter.date(from: text)
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let rule = try TransportUTCTimeZoneRule(configuration: ["utc_formats": ["yyyy-MM-dd HH:mm"]])
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
#if arch(arm64)
        let architecture = "arm64"
#else
        let architecture = "x86_64"
#endif
        for (deployment, expected) in [("11.0", [Int]()), ("13.0", [5])] {
            let target = architecture + "-apple-macosx" + deployment
            let findings = rule.validate(file: file, compilerArguments: args + ["-target", target])
            #expect(findings.compactMap(\.location.line) == expected)
        }
    }
#endif

    @Test
    func fixedAliasesKeepTheirOffsetAcrossSeasons() throws {
        for name in ["UTC", "GMT", "Etc/UTC", "Etc/GMT"] {
            let zone = try #require(TimeZone(identifier: name))
            for seconds in [0, 15_552_000, 1_577_836_800, 1_593_388_800] {
                let date = Date(timeIntervalSince1970: Double(seconds))
                #expect(zone.secondsFromGMT(for: date) == 0)
                #expect(!zone.isDaylightSavingTime(for: date))
            }
        }
    }
}
