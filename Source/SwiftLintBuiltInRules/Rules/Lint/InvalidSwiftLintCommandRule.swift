import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InvalidSwiftLintCommandRule: Rule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invalid_swiftlint_command",
        name: "Invalid SwiftLint Command",
        description: "swiftlint command is invalid",
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// swiftlint:disable unused_import",
            "// swiftlint:enable unused_import",
            "// swiftlint:disable:next unused_import",
            "// swiftlint:disable:previous unused_import",
            "// swiftlint:disable:this unused_import",
            "//swiftlint:disable:this unused_import",
            "_ = \"🤵🏼‍♀️\" // swiftlint:disable:this unused_import".asExample(excludeFromDocumentation: true),
            "_ = \"🤵🏼‍♀️ 🤵🏼‍♀️\" // swiftlint:disable:this unused_import".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "// ↓swiftlint:",
            "// ↓swiftlint: ",
            "// ↓swiftlint::",
            "// ↓swiftlint:: ",
            "// ↓swiftlint:disable",
            "// ↓swiftlint:dissable unused_import",
            "// ↓swiftlint:enaaaable unused_import",
            "// ↓swiftlint:disable:nxt unused_import",
            "// ↓swiftlint:enable:prevus unused_import",
            "// ↓swiftlint:enable:ths unused_import",
            "// ↓swiftlint:enable",
            "// ↓swiftlint:enable:",
            "// ↓swiftlint:enable: ",
            "// ↓swiftlint:disable: unused_import",
            "// s↓swiftlint:disable unused_import",
            "// 🤵🏼‍♀️↓swiftlint:disable unused_import".asExample(excludeFromDocumentation: true),
        ]).skipWrappingInCommentTests()
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        badPrefixViolations(in: file) + invalidCommandViolations(in: file)
    }

    private func badPrefixViolations(in file: SwiftLintFile) -> [StyleViolation] {
        let commands = file.commands + file.invalidCommands
        guard !commands.isEmpty else { return [] }
        let sourceLines = file.locationConverter.sourceLines
        return commands.compactMap { command in
            command.isPrecededByInvalidCharacter(in: sourceLines)
                ? styleViolation(
                    for: command,
                    in: file,
                    reason: "swiftlint command should be preceded by whitespace or a comment character"
                )
                : nil
        }
    }

    private func invalidCommandViolations(in file: SwiftLintFile) -> [StyleViolation] {
        file.invalidCommands.map { command in
            styleViolation(for: command, in: file, reason: command.invalidReason() ?? Self.description.description)
        }
    }

    private func styleViolation(for command: Command, in file: SwiftLintFile, reason: String) -> StyleViolation {
        StyleViolation(
            ruleDescription: Self.description,
            severity: configuration.severity,
            location: Location(file: file.path, line: command.line, character: command.range?.lowerBound),
            reason: reason
        )
    }
}

private extension Command {
    func isPrecededByInvalidCharacter(in sourceLines: [String]) -> Bool {
        guard line > 0, let character = range?.lowerBound, character > 1 else {
            return false
        }
        guard line <= sourceLines.count else { return false }
        let line = sourceLines[line - 1]
        // Command ranges use one-based UTF-16 columns, not extended grapheme-cluster offsets.
        let utf16 = line.utf16
        let scalars = line.unicodeScalars
        guard let commandIndex = utf16.index(utf16.startIndex, offsetBy: character - 1, limitedBy: utf16.endIndex),
              let scalarIndex = commandIndex.samePosition(in: scalars), scalarIndex > scalars.startIndex else {
            return false
        }
        // Check the immediately preceding scalar, including a combining mark after whitespace or `/`.
        let char = scalars[scalars.index(before: scalarIndex)]
        return !CharacterSet.whitespaces.union(CharacterSet(charactersIn: "/")).contains(char)
    }

    func invalidReason() -> String? {
        if action == .invalid {
            return "swiftlint command does not have a valid action"
        }
        if modifier == .invalid {
            return "swiftlint command does not have a valid modifier"
        }
        if ruleIdentifiers.isEmpty {
            return "swiftlint command does not specify any rules"
        }
        return nil
    }
}
