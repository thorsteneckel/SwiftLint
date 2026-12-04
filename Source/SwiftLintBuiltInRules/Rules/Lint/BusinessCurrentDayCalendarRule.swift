import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct BusinessCurrentDayCalendarRule: AnalyzerRule {
    var configuration = BusinessDayCalendarConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "business_current_day_calendar",
        name: "Business Current Day Calendar",
        description: "Determine today's business day with the domain calendar and its time zone",
        rationale: """
            An accounting or scheduling day can start on a different date from the device user's day.
            Inject the calendar and business time zone into the calculation. Use that calendar's
            `startOfDay(for:)` to account for daylight-saving transitions and skipped midnights.
            Configure `business_types` with module-qualified names such as `Ledger.BillingCycle`.
            The user's calendar remains appropriate for personal views.

            The analyzer checks civil-day calculations that use the current instant and a calendar whose
            time zone comes from the user's environment. It also checks `isDateInToday` in the same context.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc day(using calendar: Calendar) -> Date { calendar.startOfDay(for: Date()) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !configuration.businessTypes.isEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        var initializers: Set<AbsolutePosition>?
        let positions = UserCalendarDayCalls.positions(
            in: file, path: path, arguments: compilerArguments, businessTypes: configuration.businessTypes
        ) { input, resolver in
            guard case let .instant(expression) = input else { return true }
            guard let value = resolver.immutableValue(expression) else { return false }
            if let name = value.as(MemberAccessExprSyntax.self)?.declName.baseName, name.text == "now" {
                return resolver.foundation(name, path: ["Date", "now"])
            }
            guard let call = value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return false }
            if initializers == nil {
                initializers = Self.dateInitializers(in: file, path: path, arguments: compilerArguments)
            }
            return initializers?.contains(name.positionAfterSkippingLeadingTrivia) == true
        }
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private static func dateInitializers(
        in file: SwiftLintFile, path: URL, arguments: [String]
    ) -> Set<AbsolutePosition> {
        guard let response = try? Request.index(file: path.filepath, arguments: arguments).sendIfNotDisabled()
        else { return [] }
        let constructors = ["s:10Foundation4DateVACycfc", "s:20FoundationEssentials4DateVACycfc"]
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  let usr = entity.value["key.usr"] as? String, constructors.contains(usr),
                  let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }
}
