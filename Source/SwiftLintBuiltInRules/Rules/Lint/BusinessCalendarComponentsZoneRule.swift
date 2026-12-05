import SwiftLintCore
import SwiftSyntax

struct BusinessCalendarComponentsZoneRule: AnalyzerRule {
    var configuration = BusinessDayCalendarConfiguration<Self>()

    private static let settings = ["business_types": ["main.Billing"]]

    static let description = RuleDescription(
        identifier: "business_calendar_components_zone",
        name: "Business Calendar Components Zone",
        description: "Use the business time zone when turning civil date components into an instant",
        rationale: """
            Configure `business_types` with the qualified types whose schedules or records use a domain time zone.
            At noon on the same business date, two devices can produce different absolute instants if the
            conversion inherits the user's time zone. Set the components' time zone or supply the calendar
            that the business contract specifies. With `Calendar.date(from:)` the receiving calendar supplies
            the inherited zone. With `DateComponents.date` the calendar stored in the components supplies it.
            An explicit components time zone overrides either calendar. Personal displays can use their local zone.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            struct Billing {
                func instant(in calendar: Calendar) -> Date? {
                    calendar.date(from: DateComponents(year: 2026, month: 1, day: 12, hour: 9))
                }
            }
            """.asExample(configuration: Self.settings),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            struct Billing {
                func instant() -> Date? {
                    Calendar.current.↓date(from: DateComponents(year: 2026, month: 1, day: 12, hour: 9))
                }
            }
            """.asExample(configuration: Self.settings),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let types = configuration.businessTypes
        guard !types.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let resolver = UserCalendarDayCalls(path: path, arguments: compilerArguments, constants: visitor.constants)
        var owners = EnclosingTypeNames(path: path, arguments: compilerArguments)
        return visitor.dates.compactMap { member in
            let name = member.declName.baseName
            guard let owner = owners.name(containing: name), types.contains(owner),
                  usesDeviceZone(member, resolver: resolver) else { return nil }
            let location = Location(file: file, position: name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func usesDeviceZone(_ member: MemberAccessExprSyntax, resolver: UserCalendarDayCalls) -> Bool {
        guard let base = member.base else { return false }
        let name = member.declName.baseName
        let components: ExprSyntax
        let receiver: ExprSyntax?
        if let call = member.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == member.id {
            guard let argument = call.arguments.onlyElement, argument.label?.text == "from",
                  resolver.foundation(name, path: ["Calendar", "date(from:)"]) else { return false }
            components = argument.expression
            receiver = base
        } else {
            guard resolver.foundation(name, path: ["DateComponents", "date"]) else { return false }
            components = base
            receiver = nil
        }
        guard let creation = resolver.immutableValue(components)?.as(FunctionCallExprSyntax.self),
              let first = creation.arguments.first?.label,
              resolver.foundation(first, path: ["DateComponents", Self.initializer]),
              creation.arguments.contains(where: {
                  !["calendar", "timeZone"].contains($0.label?.text) && !$0.expression.is(NilLiteralExprSyntax.self)
              }) else { return false }
        let embedded = creation.arguments.first { $0.label?.text == "calendar" }?.expression
        guard let calendar = receiver ?? embedded,
              resolver.immutableValue(calendar)?.is(NilLiteralExprSyntax.self) != true else { return false }
        if let zone = creation.arguments.first(where: { $0.label?.text == "timeZone" }) {
            guard let value = resolver.immutableValue(zone.expression) else { return false }
            if !value.is(NilLiteralExprSyntax.self) {
                guard let zoneName = value.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      ["current", "autoupdatingCurrent"].contains(zoneName.text) else { return false }
                return resolver.foundation(zoneName, path: ["TimeZone", zoneName.text])
            }
        }
        return resolver.usesUserZone(calendar)
    }

    private static let initializer = "init(calendar:timeZone:era:year:month:day:hour:minute:second:nanosecond:" +
        "weekday:weekdayOrdinal:quarter:weekOfMonth:weekOfYear:yearForWeekOfYear:)"

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var dates = [MemberAccessExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if node.declName.baseName.text == "date" {
                dates.append(node)
            }
        }
    }
}
