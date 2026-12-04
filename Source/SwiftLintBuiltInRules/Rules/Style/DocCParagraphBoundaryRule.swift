import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocCParagraphBoundaryRule: AnalyzerRule {
    var configuration = DocCParagraphBoundaryConfiguration()

    private static let exampleConfig = ["paragraph_starts": ["Thread safety:"]]

    static let description = RuleDescription(
        identifier: "docc_paragraph_boundary",
        name: "DocC Paragraph Boundary",
        description: "Start a configured documentation paragraph on a separate Markdown paragraph",
        rationale: """
            Configure `paragraph_starts` with the literal lead-ins your project reserves for independent
            prose paragraphs, such as `Thread safety:` or `Performance:`. A single newline in Markdown
            can make that text part of the preceding sentence's paragraph or the declaration summary.

            The analyzer inserts a blank documentation line in a preview and checks that only the paragraph
            boundary changes. It preserves structured fields, lists, examples, and ordinary wrapped prose.
            A final paragraph needs no trailing blank documentation line.
            """,
        kind: .style,
        nonTriggeringExamples: [
            "/// Reads the cache.\n///\n/// Thread safety: Call from any queue.\nfunc read() {}"
                .asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            "/// Reads the cache.\n/// ↓Thread safety: Call from any queue.\nfunc read() {}"
                .asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let prefixes = configuration.paragraphStarts
        guard prefixes.isNotEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let bytes = file.contents.utf8
        return CompiledDocComment.attached(in: file).flatMap { doc -> [StyleViolation] in
            let lines = doc.lines
            return zip(lines, lines.dropFirst()).compactMap { prior, line in
                guard prior.group == line.group, let last = prior.text.last, ".!?。！？".contains(last),
                      prefixes.contains(where: { $0.isNotEmpty && line.text.hasPrefix($0 + " ") }) else { return nil }
                let start = bytes.index(bytes.startIndex, offsetBy: prior.end.utf8Offset)
                let end = bytes.index(bytes.startIndex, offsetBy: line.contentStart.utf8Offset)
                guard let gap = String(bytes: bytes[start..<end], encoding: .utf8),
                      gap.filter(\.isNewline).count == 1 else { return nil }
                let blank = gap.trimmingCharacters(in: .whitespaces)
                let piece = CompiledDocComment.Piece(text: "", start: prior.end)
                guard doc.verify(replacing: piece, with: blank, in: file, arguments: compilerArguments,
                                 comparing: { before, after in
                                     Self.separates(prior.text, line.text, before: before, after: after)
                                 }) else { return nil }
                let location = Location(file: file, position: line.contentStart)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private static func separates(_ first: String, _ second: String, before: String, after: String) -> Bool {
        let left = xmlText(first)
        let right = xmlText(second)
        let joined = "<Para>\(left) \(right)</Para>"
        let split = "<Para>\(left)</Para><Para>\(right)</Para>"
        let abstract = "<Abstract>" + joined + "</Abstract>"
        let moved = "<Abstract><Para>\(left)</Para></Abstract><Discussion><Para>\(right)</Para>"
        if CompiledDocComment.changes(before, to: after, replacing: abstract + "<Discussion>", with: moved) ||
            CompiledDocComment.changes(before, to: after, replacing: abstract, with: moved + "</Discussion>") {
            return true
        }
        guard let section = before.range(of: "</Abstract><Discussion>"),
              let closing = before.range(of: "</Discussion>"),
              section.upperBound <= closing.lowerBound else { return false }
        let body = before[section.upperBound..<closing.lowerBound]
        let paragraphs = body.replacingOccurrences(of: "<Para>", with: "").replacingOccurrences(of: "</Para>", with: "")
        guard !paragraphs.contains("<"), body.contains(joined) else { return false }
        return CompiledDocComment.changes(before, to: after, replacing: joined, with: split)
    }

    private static func xmlText(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
