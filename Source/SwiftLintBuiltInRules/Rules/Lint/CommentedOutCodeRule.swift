import SwiftLintCore

@SwiftSyntaxRule(optIn: true)
struct CommentedOutCodeRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "commented_out_code",
        name: "Commented Out Code",
        description: "Review ordinary comment groups that resemble Swift code",
        rationale: """
            This optional advisory parses contiguous standalone line comments and ordinary block comments as Swift.
            It reports at least two supported declarations or statements, or a function, struct, class, enum, or
            selected control-flow block containing at least two supported body items, when the fragment parses
            without syntax errors. This minimum is an uncalibrated conservative proposal, not proof that the code
            was abandoned. Real examples and pseudocode can be syntactically identical to old code; review each
            finding and use exclusions when needed. The rule does not remove or rewrite comments.

            DocC and nested block comments, inline comments after code, tool commands, recognizable examples,
            licenses and generated-file markers are excluded. Nearby example or license markers cause a conservative
            skip, as do recognizable Markdown fences in comments. Fragments containing comments, macros, or
            conditional directives are skipped. A starred block-comment line is accepted only when its decoration
            and Swift declaration are unambiguous. Groups longer than 40 lines or 8,192 bytes of raw comment
            content are skipped to bound parsing work, including any inline directive text. A marker inside an
            oversized, unparsed group may conservatively suppress findings elsewhere in the file. The raw group limit
            can also combine lines that a later directive check would separate. A successful parse does not resolve
            names or types. Incomplete fragments, many expressions,
            and intentional examples without identifying markers remain ambiguous. The rule checks declarations and
            selected statements rather than every possible Swift fragment; no formatter convention is required.

            SwiftLint can interpret directive-looking text in an outer line comment even when it resembles a string
            in the candidate fragment. Multiple directive markers on one line remain subject to command parsing.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// A short explanation\n// with another line",
            "/// let a = 1\n/// let b = 2",
            "// Example:\n// let a = 1\n// let b = 2",
            "let text = \"// let a = 1\\n// let b = 2\"",
            "// let a = 1",
        ]).skipWrappingInCommentTests(),
        triggeringExamples: #examples([
            "// ↓let a = 1\n// let b = 2",
            "// ↓work()\n// return",
            "/* ↓let a = 1\nlet b = 2 */",
            "// ↓func work() {\n//   let a = 1\n//   use(a)\n// }",
            "// ↓struct S {\n//   let a = 1\n//   let b = 2\n// }",
        ]).skipWrappingInCommentTests()
    )
}
