import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct BusinessTimestampDayCalendarRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksOnlyTheDayConversionForConfiguredTypes() throws {
        let path = URL.cwd.appending(path: "Days.swift")
        let code = """
            import Foundation
            struct Ledger {
                func check(_ seconds: TimeInterval, using calendar: Calendar) {
                    let instant = Date(timeIntervalSince1970: seconds)
                    let local = Calendar.current
                    _ = local.startOfDay(for: instant)
                    _ = local.dateComponents([.year, .month, .day], from: instant)
                    _ = local.startOfDay(for: Date(timeIntervalSince1970: seconds).addingTimeInterval(60))
                    _ = local.startOfDay(for: NSDate(timeIntervalSince1970: seconds) as Date)
                    _ = local.dateInterval(of: .hour, for: instant)
                    _ = calendar.startOfDay(for: instant)
                    _ = local.startOfDay(for: Date.now)
                }
            }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try BusinessTimestampDayCalendarRule(configuration: ["business_types": ["App.Ledger"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [6, 7, 8, 9])
        #expect(BusinessTimestampDayCalendarRule().validate(file: file, compilerArguments: args).isEmpty)
    }

    @Test
    func sameInstantBelongsToTwoDifferentDates() throws {
        let instant = Date(timeIntervalSince1970: 0)
        var business = Calendar(identifier: .gregorian)
        business.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        #expect(business.component(.year, from: instant) == 1969)
        #expect(business.component(.day, from: instant) == 31)
        #expect(utc.component(.year, from: instant) == 1970)
        #expect(utc.component(.day, from: instant) == 1)
    }
}
