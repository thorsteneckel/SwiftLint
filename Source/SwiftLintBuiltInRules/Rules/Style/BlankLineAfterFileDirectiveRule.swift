import Foundation
import SwiftLintCore

struct BlankLineAfterFileDirectiveRule: OptInRule, SourceKitFreeRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_after_file_directive",
        name: "Blank Line After File Directive",
        description: "Separate a SwiftPM tools-version header or Swift script shebang from following code",
        rationale: """
            Enable this rule when the project separates file directives from its first code line with a blank
            line. Check Package.swift and versioned manifests for an initial tools-version directive. Swift
            scripts may use /usr/bin/swift or /usr/bin/env swift on their first line. Keep adjacent explanatory
            comments together and leave ordinary #if blocks alone. This is a layout preference and does not
            validate or move a directive.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "#!/usr/bin/env swift\n\nprint(1)",
            "#if canImport(Foundation)\nimport Foundation\n#endif\nstruct Service {}"
                .asExample(testMultiByteOffsets: false),
        ]),
        triggeringExamples: #examples([
            "#!/usr/bin/env swift\n↓print(1)".asExample(testMultiByteOffsets: false, testDisableCommand: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        let lines = file.contents.utf8.split(separator: 10, maxSplits: 2, omittingEmptySubsequences: false)
        guard let path = file.path, lines.count >= 2 else { return [] }
        let header = lines[0]
        guard !header.starts(with: [0xEF, 0xBB, 0xBF]),
              let first = String(bytes: header.last == 13 ? header.dropLast() : header, encoding: .utf8),
              let second = String(bytes: lines[1], encoding: .utf8) else { return [] }
        let next = second.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.isEmpty, !next.hasPrefix("//"), !next.hasPrefix("/*"), !next.hasPrefix("#!"),
              Self.isDirective(first, path: path), Self.hasUnmarkedHeader(at: path) else { return [] }
        let location = Location(file: path, line: 2, character: 1)
        return [StyleViolation(ruleDescription: Self.description, severity: configuration.severity, location: location)]
    }

    private static func hasUnmarkedHeader(at path: URL) -> Bool {
        // File readers can consume a UTF-8 BOM, but the interpreter marker must start at byte zero.
        guard let handle = try? FileHandle(forReadingFrom: path) else { return false }
        defer { try? handle.close() }
        guard let prefix = try? handle.read(upToCount: 3) else { return false }
        return !prefix.starts(with: [0xEF, 0xBB, 0xBF])
    }

    private static func isDirective(_ first: String, path: URL) -> Bool {
        let versioned = #/Package@swift-[0-9]+(?:\.[0-9]+){0,2}\.swift/#
        let name = path.lastPathComponent
        if name == "Package.swift" || name.wholeMatch(of: versioned) != nil {
            return isToolsVersion(first)
        }
        guard path.pathExtension.isEmpty || path.pathExtension == "swift", first.hasPrefix("#!") else { return false }
        let launcher = first.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" })
        return launcher == ["/usr/bin/swift"] || launcher == ["/usr/bin/env", "swift"]
    }

    private static func isToolsVersion(_ first: String) -> Bool {
        let header = #/([ \t]*//[ \t]*swift-tools-version:[ \t]*)([0-9]+\.[0-9]+(?:\.[0-9]+)?)(?:;.*)?/#
        guard let match = first.lowercased().wholeMatch(of: header) else { return false }
        let parts = match.2.split(separator: ".")
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count, let major = numbers.first else { return false }
        if major > 5 || (major == 5 && numbers[1] >= 4) {
            return true
        }
        return match.1 == "// swift-tools-version:"
    }
}
