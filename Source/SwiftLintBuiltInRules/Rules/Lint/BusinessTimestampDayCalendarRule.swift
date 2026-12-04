import SwiftLintCore
import SwiftSyntax

struct BusinessTimestampDayCalendarRule: AnalyzerRule {
    var configuration = BusinessDayCalendarConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "business_timestamp_day_calendar",
        name: "Business Timestamp Day Calendar",
        description: "Use the domain calendar and its time zone to determine the business day of this Unix timestamp",
        rationale: """
            A Unix timestamp identifies an instant. Converting seconds to Date preserves that instant.
            Assigning it to a billing or planning day additionally requires a calendar and time zone.
            For example, midnight at the Unix epoch falls on January 1 in UTC and December 31 in Los Angeles.

            Configure `business_types` with the module-qualified names of types that define these boundaries.
            Use the agreed calendar when taking the start of day, requesting day components or comparing
            dates at day granularity. Personal views can use the user's calendar.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc instant(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, !configuration.businessTypes.isEmpty else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let positions = UserCalendarDayCalls.positions(
            in: file, path: path, arguments: compilerArguments, businessTypes: configuration.businessTypes
        ) { input, resolver in
            guard case let .instant(value) = input else { return false }
            return Self.isTimestamp(value, resolver: resolver)
        }
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private static func isTimestamp(_ expression: ExprSyntax, resolver: UserCalendarDayCalls) -> Bool {
        var current = expression
        var visited = Set<SyntaxIdentifier>()
        while let value = resolver.immutableValue(current), visited.insert(value.id).inserted {
            if let source = bridgedDate(value, resolver: resolver) {
                current = source
                continue
            }
            guard let call = value.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement
            else { return false }
            if let label = item.label, label.text == "timeIntervalSince1970" {
                let name = "init(timeIntervalSince1970:)"
                return resolver.foundation(label, path: ["Date", name]) ||
                    resolver.foundation(label, path: ["NSDate", name])
            }
            guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  member.declName.baseName.text == "addingTimeInterval",
                  resolver.foundation(member.declName.baseName, path: ["Date", "addingTimeInterval(_:)"])
            else { return false }
            current = base
        }
        return false
    }

    private static func bridgedDate(_ value: ExprSyntax, resolver: UserCalendarDayCalls) -> ExprSyntax? {
        guard let sequence = value.as(SequenceExprSyntax.self), sequence.elements.count == 3 else { return nil }
        let elements = Array(sequence.elements)
        guard let cast = elements[1].as(UnresolvedAsExprSyntax.self), cast.questionOrExclamationMark == nil,
              let type = elements[2].as(TypeExprSyntax.self)?.type,
              let name = type.as(IdentifierTypeSyntax.self)?.name ?? type.as(MemberTypeSyntax.self)?.name,
              resolver.foundation(name, path: ["Date"]) else { return nil }
        return elements[0]
    }
}
