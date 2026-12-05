import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RedundantISOUTCNormalizationRule: AnalyzerRule {
    var configuration = ISOUTCNormalizationConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "redundant_iso_utc_normalization",
        name: "Redundant ISO UTC Normalization",
        description: "Pass an RFC 3339 timestamp directly to the internet date-time parser that accepts its UTC suffix",
        rationale: """
            Foundation's ISO8601DateFormatter accepts both Z and +00:00 for an internet date-time.
            Replacing every Z before parsing performs another string operation. The rule checks UTC literals
            on the lint host. For dynamic timestamps, list the fully qualified functions whose contract
            guarantees RFC 3339 under `rfc3339_input_sources`, for example `Wire.Timestamp.read()`.

            Verify accepted precision and offsets on the oldest Foundation runtime your product supports
            before removing a compatibility workaround. The rule leaves this decision to the developer.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = LocalDateFormatterSettings(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants,
                                sources: configuration.rfc3339InputSources)
        return visitor.parsers.compactMap { parse in
            guard let replacement = resolver.replacement(parse.input),
                  let settings = visitor.settings(for: parse, owner: "ISO8601DateFormatter",
                                                  properties: ["formatOptions"], path: path,
                                                  arguments: compilerArguments),
                  let formatter = resolver.formatter(options: settings["formatOptions"]),
                  resolver.accepts(replacement.input, with: formatter) else { return nil }
            let location = Location(file: file, position: replacement.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}

private extension RedundantISOUTCNormalizationRule {
    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants
        let sources: Set<String>

        func replacement(_ expression: ExprSyntax) -> (name: TokenSyntax, input: ExprSyntax)? {
            guard let call = expression.as(FunctionCallExprSyntax.self),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self), let input = member.base,
                  member.declName.baseName.text == "replacingOccurrences", call.arguments.count == 2,
                  let first = call.arguments.first, first.label?.text == "of", literal(first.expression) == "Z",
                  let last = call.arguments.last, last.label?.text == "with", literal(last.expression) == "+00:00",
                  resolved(member.declName.baseName) == [
                      "Foundation",
                      "StringProtocol",
                      "replacingOccurrences(of:with:options:range:)",
                  ] else { return nil }
            return (member.declName.baseName, input)
        }

        func formatter(options: ExprSyntax?) -> ISO8601DateFormatter? {
            let formatter = ISO8601DateFormatter()
            guard let options else {
                return formatter.formatOptions == .withInternetDateTime ? formatter : nil
            }
            guard let value = immutable(options) else { return nil }
            let members = value.as(ArrayExprSyntax.self)?.elements.map(\.expression) ?? [value]
            var flags = ISO8601DateFormatter.Options()
            for expression in members {
                guard let name = expression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                      resolved(name) == ["Foundation", "ISO8601DateFormatter", "Options", name.text] else { return nil }
                switch name.text {
                case "withInternetDateTime": flags.insert(.withInternetDateTime)
                case "withFractionalSeconds": flags.insert(.withFractionalSeconds)
                default: return nil
                }
            }
            guard flags.contains(.withInternetDateTime) else { return nil }
            formatter.formatOptions = flags
            return formatter
        }

        func accepts(_ expression: ExprSyntax, with formatter: ISO8601DateFormatter) -> Bool {
            if let text = literal(expression) {
                return equivalentUTC(text, with: formatter)
            }
            guard sources.isNotEmpty, let call = immutable(expression)?.as(FunctionCallExprSyntax.self),
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let source = resolved(name, requiringSystem: false),
                  sources.contains(source.joined(separator: ".")) else {
                return false
            }
            let sample = formatter.formatOptions.contains(.withFractionalSeconds)
                ? "2024-02-29T11:22:33.123Z" : "2024-02-29T11:22:33Z"
            return equivalentUTC(sample, with: formatter)
        }

        private func equivalentUTC(_ text: String, with formatter: ISO8601DateFormatter) -> Bool {
            let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z\z"#
            guard text.range(of: pattern, options: .regularExpression) != nil,
                  let date = formatter.date(from: text),
                  formatter.string(from: date).prefix(19) == text.prefix(19) else {
                return false
            }
            return formatter.date(from: String(text.dropLast()) + "+00:00") == date
        }

        private func literal(_ expression: ExprSyntax) -> String? {
            immutable(expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }

        private func immutable(_ expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        private func resolved(_ name: TokenSyntax, requiringSystem: Bool = true) -> [String]? {
            ResolvedSymbolPath(at: name, in: path, compilerArguments: arguments,
                               requiringSystem: requiringSystem)?.components
        }
    }
}
