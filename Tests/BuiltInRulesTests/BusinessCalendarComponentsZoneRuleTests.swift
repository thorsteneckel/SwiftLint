import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct BusinessCalendarComponentsZoneRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func resolvesTheCalendarAndComponentOverrides() throws {
        let path = URL.cwd.appending(path: "ComponentZone.swift")
        let source = """
            import Foundation
            struct Billing {
                func read(_ zone: TimeZone, calendar: Calendar) {
                    let fields = DateComponents(year: 2026, month: 9, day: 24, hour: 12)
                    _ = Calendar.current.date(from: fields)
                    _ = calendar.date(from: fields)
                    _ = DateComponents(calendar: .current, year: 2026, hour: 12).date
                    _ = DateComponents(calendar: .current, timeZone: zone, year: 2026).date
                    _ = DateComponents(year: 2026).date
                    _ = calendar.date(from: DateComponents(timeZone: .current, year: 2026))
                    _ = calendar.date(from: DateComponents(timeZone: zone, year: 2026))
                }
            }
            """
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let arguments = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        let rule = try BusinessCalendarComponentsZoneRule(configuration: ["business_types": ["App.Billing"]])
        #expect(rule.validate(file: file, compilerArguments: arguments).compactMap(\.location.line) == [5, 7, 10])
        #expect(BusinessCalendarComponentsZoneRule().validate(file: file, compilerArguments: arguments).isEmpty)
    }

    @Test
    func componentTimeZoneOverridesTheReceivingAndEmbeddedCalendars() throws {
        var receiver = Calendar(identifier: .gregorian)
        receiver.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        var embedded = receiver
        embedded.timeZone = try #require(TimeZone(secondsFromGMT: 7200))
        var fields = DateComponents(calendar: embedded, year: 2026, month: 1, day: 12, hour: 9)
        let receiverDate = try #require(receiver.date(from: fields))
        let embeddedDate = try #require(fields.date)
        #expect(receiverDate.timeIntervalSince(embeddedDate) == 7200)
        fields.timeZone = try #require(TimeZone(secondsFromGMT: -18_000))
        #expect(receiver.date(from: fields) == fields.date)
        #expect(try #require(fields.date).timeIntervalSince(receiverDate) == 18_000)
    }
}
