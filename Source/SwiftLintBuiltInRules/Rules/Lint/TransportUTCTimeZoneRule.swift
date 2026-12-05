import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct TransportUTCTimeZoneRule: AnalyzerRule {
    var configuration = TransportUTCTimeZoneConfiguration()

    static let description = RuleDescription(
        identifier: "transport_utc_time_zone",
        name: "Transport UTC Time Zone",
        description: "Use the shared GMT time zone for configured fixed-UTC wire formats",
        rationale: """
            List the project's fixed-UTC parsing formats under `utc_formats` to prefer Foundation's
            `TimeZone.gmt` at formatter assignments. Several identifiers and a zero-second offset represent the
            same fixed offset for parsing. Their identifier strings can differ when displayed or serialized.
            The rule offers a style diagnostic for fresh local formatters and leaves the change to the developer.

            The proposed property must be available for the source file's deployment target. Regional zones,
            runtime abbreviations and user preferences are preserved.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.utcFormats.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = LocalDateFormatterSettings(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants)
        var checked = Set<AbsolutePosition>()
        return visitor.parsers.compactMap { parse in
            guard let settings = visitor.settings(for: parse, owner: "DateFormatter",
                                                  properties: ["dateFormat", "locale", "timeZone"],
                                                  path: path, arguments: compilerArguments),
                  let format = settings["dateFormat"],
                  settings["locale"].map({ $0.position < format.position }) ?? true,
                  let text = resolver.literal(format), configuration.utcFormats.contains(text),
                  let zone = settings["timeZone"], checked.insert(zone.positionAfterSkippingLeadingTrivia).inserted,
                  resolver.isFixedUTC(zone), resolver.acceptsGMT(inPlaceOf: zone, contents: file.contents) else {
                return nil
            }
            let location = Location(file: file, position: zone.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}

private extension TransportUTCTimeZoneRule {
    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func literal(_ expression: ExprSyntax) -> String? {
            immutable(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }

        func isFixedUTC(_ expression: ExprSyntax) -> Bool {
            let value = immutable(expression)
            let input = value?.as(ForceUnwrapExprSyntax.self).flatMap { immutable($0.expression) } ?? value
            guard let call = input?.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
                  let label = item.label, ["secondsFromGMT", "identifier"].contains(label.text),
                  let parts = ResolvedSymbolPath(at: label, in: path, compilerArguments: arguments,
                                                 requiringSystem: true)?.components, parts.count == 3,
                  ["Foundation", "FoundationEssentials"].contains(parts[0]), parts[1] == "TimeZone",
                  parts[2] == "init(" + label.text + ":)" else { return false }
            if label.text == "identifier" {
                guard let identifier = literal(item.expression) else { return false }
                return ["UTC", "GMT", "Etc/UTC", "Etc/GMT"].contains(identifier)
            }
            return immutable(item.expression)?.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 0
        }

        func acceptsGMT(inPlaceOf expression: ExprSyntax, contents: String) -> Bool {
            let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
            var bytes = Array(contents.utf8)
            let receiver = "TimeZone."
            bytes.replaceSubrange(start..<end, with: (receiver + "gmt").utf8)
            guard let replacement = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: replacement, compilerArguments: arguments) { virtual, inputs in
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: virtual.filepath, offset: ByteCount(start + receiver.utf8.count), arguments: inputs
                )
                guard let result = try? request.sendIfNotDisabled(), let usr = result["key.usr"] as? String else {
                    return false
                }
                return usr == "s:10Foundation8TimeZoneV3gmtACvpZ" ||
                    usr == "s:20FoundationEssentials8TimeZoneV3gmtACvpZ"
            }
        }

        private func immutable(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }
    }
}
