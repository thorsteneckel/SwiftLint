import SwiftLintCore

struct LeadingByteOrderMarkRule: OptInRule, ByteOrderMarkRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "leading_byte_order_mark",
        name: "Leading Byte Order Mark",
        description: "Swift source should omit the leading UTF-8 byte order mark",
        rationale: """
            Enable this rule in repositories that store Swift as UTF-8 without a signature.
            It checks the initial bytes of a UTF-8 source file or standard input, including a file
            that contains only the mark. A leading U+FEFF in a virtual Swift source has the same
            spelling. Use the usual file exclusions for byte-exact fixtures or generated sources.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let value = 1",
            "let value = \"\u{FEFF}\"",
            "// \u{FEFF} inside a comment",
        ]),
        triggeringExamples: #examples([
            "↓\u{FEFF}let value = 1",
            "↓\u{FEFF}#!/usr/bin/swift\nprint(42)",
        ]).skipWrappingInCommentTests().skipWrappingInStringTests()
            .skipMultiByteOffsetTests().skipDisableCommandTests()
    )

    func validate(utf8Snapshot file: SwiftLintFile) -> [StyleViolation] {
        guard file.hasLeadingByteOrderMark else { return [] }
        let location = Location(file: file.path, line: 1, character: 1)
        return [StyleViolation(ruleDescription: Self.description, severity: configuration.severity, location: location)]
    }
}
