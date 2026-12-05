import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SimpleExtendedRegexDelimiterRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "simple_extended_regex_delimiter",
        name: "Simple Extended Regex Delimiter",
        description: "Review extended regex delimiters around a simple ASCII pattern",
        rationale: """
            A project may choose bare slash delimiters for simple regex patterns. This optional advisory checks
            extended native Swift regex literals only when the nonempty pattern contains printable ASCII without
            whitespace, slashes, pound signs, or backslashes. Character classes, quantifiers, and other simple regex
            syntax are included. Unicode, escapes, interpolation, multiline patterns, strings passed to regex engines,
            and RegexBuilder are outside this narrow check. Extended delimiters may be intentional.
            This check validates patterns with Swift's runtime regex parser but does not guarantee that bare slash
            syntax compiles in the target language mode or context. For example, `=#/a/#` may need whitespace
            to become `= /a/`. No automatic correction is offered.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let regex = /abc123/",
            "let regex = #/abc def/#",
            "let regex = #/a/b/#",
            "let regex = #/\\d/#",
            "let regex = #/é/#",
            "let regex = #/\nabc\n/#",
            "let pattern = \"abc\"",
            "// let regex = #/abc/#",
            "let regex = #/abc/".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let regex = ↓#/a/#",
            "let regex = ↓#/abc123/#",
            "let regex = ↓##/A0/##",
            "let regex = ↓###/abc/###",
            "let regex=↓#/a/#",
            "let regex = ↓#/[abc]/#",
            "let regex = ↓#/a.b/#",
            "let regex = ↓#/a-b/#",
            "let regex = ↓#/(?i)abc/#",
            "let regex = ↓#/abc{1}/#",
            "let emoji = \"😀\"; let regex = ↓#/abc/#".asExample(testWrappingInString: false),
        ])
    )
}

private extension SimpleExtendedRegexDelimiterRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: RegexLiteralExprSyntax) {
            guard !node.hasError, let opening = node.openingPounds, let closing = node.closingPounds,
                  opening.presence == .present, closing.presence == .present, opening.text == closing.text,
                  node.openingSlash.presence == .present, node.closingSlash.presence == .present,
                  node.regex.presence == .present,
                  case let .regexLiteralPattern(pattern) = node.regex.tokenKind else { return }

            let bytes = pattern.utf8
            guard !bytes.isEmpty,
                  bytes.allSatisfy({ (33...126).contains($0) && $0 != 35 && $0 != 47 && $0 != 92 }),
                  (try? Regex(pattern)) != nil
            else { return }
            violations.append(opening.positionAfterSkippingLeadingTrivia)
        }
    }
}
