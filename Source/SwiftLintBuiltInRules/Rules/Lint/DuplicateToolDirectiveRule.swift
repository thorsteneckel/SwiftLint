import Foundation
import SourceKittenFramework
import SwiftLintCore

struct DuplicateToolDirectiveRule: OptInRule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_tool_directive",
        name: "Duplicate Tool Directive",
        description: "Remove an immediately repeated directive with the same scope and contents",
        rationale: """
            Adjacent identical standalone SwiftLint enable or disable commands leave the enabled rule set unchanged.
            A line-scoped command has a different target on every line, so the check excludes previous, this and next.
            It also recognizes adjacent copies of the initial swift-tools-version header in a SwiftPM manifest.
            Different actions, identifiers, explanations and version strings are left alone.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// swiftlint:disable force_cast\n// swiftlint:enable force_cast",
            "// swiftlint:disable:next force_cast\n// swiftlint:disable:next force_cast",
            "// swiftlint:disable force_cast\n\n// swiftlint:disable force_cast",
            "// swiftlint:disable force_cast - first\n// swiftlint:disable force_cast - second",
            "let a = b as! C // swiftlint:disable force_cast\n// swiftlint:disable force_cast",
        ]),
        triggeringExamples: #examples([
            "// swiftlint:disable force_cast\n// ↓swiftlint:disable force_cast",
            "// swiftlint:enable force_cast\n// ↓swiftlint:enable force_cast",
        ]).skipWrappingInCommentTests()
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        let commands = file.commands
        let lines = file.contents.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let duplicates = zip(commands, commands.dropFirst()).compactMap { first, next -> StyleViolation? in
            guard first.line + 1 == next.line, first.modifier == nil, next.modifier == nil,
                  first.action == next.action, first.ruleIdentifiers == next.ruleIdentifiers,
                  lines.indices.contains(first.line - 1), lines.indices.contains(next.line - 1) else { return nil }
            let original = lines[first.line - 1].trimmingCharacters(in: .whitespacesAndNewlines)
            let repeated = lines[next.line - 1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard original == repeated, original.hasPrefix("//"),
                  original.dropFirst(2).drop(while: \.isWhitespace).hasPrefix("swiftlint:") else { return nil }
            return violation(file, line: next.line, character: next.range?.lowerBound)
        }
        return duplicates + repeatedManifestHeaders(in: file, lines: lines)
    }

    private func repeatedManifestHeaders(in file: SwiftLintFile, lines: [Substring]) -> [StyleViolation] {
        guard let name = file.path?.lastPathComponent,
              name == "Package.swift" || name.wholeMatch(of: #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#) != nil,
              let header = lines.first,
              header.wholeMatch(of: #/// swift-tools-version:[ \t]*[0-9]+\.[0-9]+(?:\.[0-9]+)?[ \t]*/#) != nil
        else { return [] }
        return lines.enumerated().dropFirst().prefix { $0.element == header }
            .map { violation(file, line: $0.offset + 1, character: 4) }
    }

    private func violation(_ file: SwiftLintFile, line: Int, character: Int?) -> StyleViolation {
        StyleViolation(
            ruleDescription: Self.description,
            severity: configuration.severity,
            location: Location(file: file.path, line: line, character: character)
        )
    }
}
