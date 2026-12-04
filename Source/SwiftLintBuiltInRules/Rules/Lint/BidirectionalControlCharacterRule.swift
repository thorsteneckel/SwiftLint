import Foundation
import SwiftLintCore

struct BidirectionalControlCharacterRule: OptInRule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "bidirectional_control_character",
        name: "Bidirectional Control Character",
        description: "Make bidirectional Unicode controls visible in Swift source",
        rationale: """
            An invisible direction control can change the displayed order of nearby code, comments, or string content.
            The diagnostic names the code point so the author can inspect the original text. When the character is
            deliberate string data, a Unicode escape preserves its value and keeps the source readable. Ordinary
            letters in right-to-left scripts are allowed. A fixture that needs the literal scalar can disable the
            rule explicitly.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let greeting = \"مرحبا\"",
            #"let direction = "\u{202E}""#,
        ]),
        triggeringExamples: #examples([
            "// review ↓\u{202E}this line",
            "let mark = \"↓\u{061C}\"",
        ]).skipWrappingInCommentTests().skipWrappingInStringTests()
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        let source = file.contents
        guard source.unicodeScalars.contains(where: \.properties.isBidiControl) else { return [] }
        let lines = source.split(omittingEmptySubsequences: false) { character in
            character == "\n" || character == "\r\n" || character == "\r"
        }
        var violations = [StyleViolation]()
        for (index, line) in lines.enumerated() {
            var column = 1
            for scalar in line.unicodeScalars {
                defer { column += scalar.utf16.count }
                guard scalar.properties.isBidiControl else { continue }
                let codePoint = String(format: "U+%04X", scalar.value)
                violations.append(StyleViolation(
                    ruleDescription: Self.description,
                    severity: configuration.severity,
                    location: Location(file: file.path, line: index + 1, character: column),
                    reason: "Source contains the bidirectional control character \(codePoint)"
                ))
            }
        }
        return violations
    }
}
