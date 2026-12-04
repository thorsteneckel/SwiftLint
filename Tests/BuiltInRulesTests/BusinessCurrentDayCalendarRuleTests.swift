import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct BusinessCurrentDayCalendarRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func checksTheClockAndCalendarInConfiguredBusinessTypes() throws {
        let path = URL.cwd.appending(path: "Days.swift")
        let code = """
            import Foundation
            struct Billing {
                func check(_ calendar: Calendar, instant: Date) {
                    let local = Calendar.current
                    _ = local.startOfDay(for: Date())
                    _ = Calendar.autoupdatingCurrent.isDateInToday(instant)
                    _ = local.component(.day, from: .now)
                    _ = calendar.startOfDay(for: Date())
                    _ = local.startOfDay(for: instant)
                }
            }
            struct Personal { func today() -> Date { Calendar.current.startOfDay(for: .now) } }
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try BusinessCurrentDayCalendarRule(configuration: ["business_types": ["App.Billing"]])
        #expect(rule.validate(file: file, compilerArguments: args).compactMap(\.location.line) == [5, 6, 7])
        #expect(BusinessCurrentDayCalendarRule().validate(file: file, compilerArguments: args).isEmpty)
    }

    @Test
    func businessDaysCrossDaylightSavingTransitions() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        var business = Calendar(identifier: .gregorian)
        business.timeZone = zone
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        let noon = try #require(business.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        let interval = try #require(business.dateInterval(of: .day, for: noon))
        #expect(interval.duration == 23 * 60 * 60)
        #expect(business.startOfDay(for: noon) != utc.startOfDay(for: noon))
    }
}
