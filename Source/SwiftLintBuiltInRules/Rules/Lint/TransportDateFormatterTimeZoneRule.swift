import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct TransportDateFormatterTimeZoneRule: AnalyzerRule {
    var configuration = TransportDateFormatConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "transport_date_formatter_time_zone",
        name: "Transport Date Formatter Time Zone",
        description: "Specify a time zone when parsing a configured transport format without a zone field",
        rationale: """
            Foundation's DateFormatter uses the system time zone when its timeZone is unspecified. A local
            timestamp such as 2026-01-15 12:00 can therefore identify different instants on two devices.
            List the project's wire formats under `transport_formats` and set the formatter's timeZone to
            the zone required by that format. Quoted letters in a date pattern, such as a literal 'Z', are text.

            The rule checks a fresh local formatter with statically known settings. A format containing a
            time zone field can consume the zone from the input. Calendar displays, injected formatters,
            epoch timestamps and reads of the current time can have other requirements.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            import Foundation
            func parse(_ text: String) {
                let formatter = DateFormatter()
                formatter.timeZone = TimeZone(secondsFromGMT: 0)
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                _ = formatter.date(from: text)
            }
            """.asExample(configuration: ["transport_formats": ["yyyy-MM-dd HH:mm"]]),
        ],
        triggeringExamples: [
            """
            import Foundation
            func parse(_ text: String) {
                let formatter = DateFormatter()
                formatter.dateFormat = "yyyy-MM-dd HH:mm"
                _ = formatter.↓date(from: text)
            }
            """.asExample(configuration: ["transport_formats": ["yyyy-MM-dd HH:mm"]]),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.transportFormats.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = LocalDateFormatterSettings(viewMode: .sourceAccurate)
        visitor.walk(tree)
        return visitor.parsers.compactMap { parse in
            guard let settings = visitor.settings(for: parse, owner: "DateFormatter",
                                                  properties: ["dateFormat", "locale", "timeZone"],
                                                  path: path, arguments: compilerArguments),
                  let format = settings["dateFormat"], settings["timeZone"]?.is(NilLiteralExprSyntax.self) != false,
                  settings["locale"].map({ $0.position < format.position }) ?? true else { return nil }
            var visited = Set<Int>()
            guard let value = visitor.constants.value(
                of: format, in: path, arguments: compilerArguments, visited: &visited
            ),
                  let text = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  configuration.transportFormats.contains(text), hasNoZoneField(text) else { return nil }
            let location = Location(file: file, position: parse.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func hasNoZoneField(_ format: String) -> Bool {
        var quoted = false
        for char in format {
            if char == "'" {
                quoted.toggle()
            } else if !quoted, "zZvVOXx".contains(char) {
                return false
            }
        }
        return !quoted
    }
}
