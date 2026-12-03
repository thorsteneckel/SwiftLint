import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct UnneededExtendedStringDelimiterRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unneeded_extended_string_delimiter",
        name: "Unneeded Extended String Delimiter",
        description: "Review extended delimiters on simple single-line strings",
        rationale: """
            This optional style advisory checks single-line extended string literals that contain one
            text segment without backslashes, double quotes, or line breaks. Their text can also be written in an
            ordinary string literal. Extended delimiters may nevertheless be intentional, for example to keep a
            DSL consistent. This rule does not infer that intent or offer an automatic correction; macros can
            observe source spelling. Literals within macro invocations or attribute arguments are skipped.

            Multiline strings, interpolations, regex literals, malformed literals, and strings with
            backslashes or quotes are outside this deliberately narrow check. All syntactically present
            conditional-compilation branches are checked without evaluating build settings. Generated files are
            not identified automatically; use file exclusions where appropriate.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let text = \"hello\"",
            ##"let text = #"hello\nworld"#"##,
            ##"let text = #"hello \(name)"#"##,
            ##"let text = #"hello \#(name)"#"##,
            ##"let text = #"a "quoted" word"#"##,
            "let text = #\"\"\"\nhello\nworld\n\"\"\"#",
            "let regex = #/hello/#",
            "// let text = #\"hello\"#",
            "let text = #example(#\"hello\"#)",
            "let text = #example(#\"\"#)",
            "@Example(value: #\"hello\"#)\nstruct S {}",
            "let text = #\"hello\"".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let text = ↓#\"hello\"#".asExample(testWrappingInString: false),
            ##"let text = ↓#""#"##.asExample(testWrappingInString: false),
            ###"let text = ↓##""##"###.asExample(testWrappingInString: false),
            "let text = ↓###\"hello\"###".asExample(testWrappingInString: false),
            "let text = ↓#\"hash # inside\"#".asExample(testWrappingInString: false),
            "let text = ↓#\"Grüße 😀\"#".asExample(testWrappingInString: false),
            "let emoji = \"😀\"; let text = ↓##\"hello\"##".asExample(testWrappingInString: false),
            "#if DEBUG\nlet text = ↓#\"hello\"#\n#endif".asExample(testWrappingInString: false),
        ])
    )
}

private extension UnneededExtendedStringDelimiterRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: StringLiteralExprSyntax) {
            guard !node.hasError, let opening = node.openingPounds, let closing = node.closingPounds,
                  opening.presence == .present, closing.presence == .present, opening.text == closing.text,
                  !opening.text.isEmpty, node.openingQuote.tokenKind == .stringQuote,
                  node.openingQuote.presence == .present, node.closingQuote.presence == .present,
                  node.segments.count == 1, let segment = node.segments.first?.as(StringSegmentSyntax.self),
                  segment.content.presence == .present,
                  !segment.content.text.utf8.contains(where: { [10, 13, 34, 92].contains($0) }),
                  !isInsideMacroOrAttribute(node) else { return }
            violations.append(opening.positionAfterSkippingLeadingTrivia)
        }

        private func isInsideMacroOrAttribute(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
