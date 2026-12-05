import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocCIndentedSectionHeadingRule: AnalyzerRule {
    var configuration = DocCIndentedSectionHeadingConfiguration()

    static let description = RuleDescription(
        identifier: "docc_indented_section_heading",
        name: "DocC Indented Section Heading",
        description: "Review a configured DocC section title rendered as an indented code listing",
        rationale: """
            List the level-two sections expected immediately after an API summary under `expected_sections`,
            for example Discussion or Overview. Four spaces can make Markdown render a heading as code.
            The rule asks the compiler to render the existing documentation and a dedented version.
            It reports only when that one top-level listing becomes the intended heading and all other
            documentation markup stays identical.

            Code samples, fenced blocks, nested lists and headings within examples may need their indentation.
            The rule leaves the final formatting decision to the documentation author.
            """,
        kind: .style,
        nonTriggeringExamples: [
            """
            /// Returns the cached item.
            ///
            /// ## Discussion
            ///
            /// The result is cached.
            public func item() {}
            """.asExample(configuration: ["expected_sections": ["Discussion"]]),
        ],
        triggeringExamples: [
            """
            /// Returns the cached item.
            ///
            ///     ↓## Discussion
            ///
            /// The result is cached.
            public func item() {}
            """.asExample(configuration: ["expected_sections": ["Discussion"]]),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard !configuration.expectedSections.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        return CompiledDocComment.attached(in: file).compactMap { doc in
            guard let candidate = section(in: doc),
                  doc.verify(replacing: candidate.piece, with: candidate.replacement, in: file,
                             arguments: compilerArguments, comparing: candidate.becomesHeading) else { return nil }
            let location = Location(file: file, position: candidate.position)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private func section(in doc: CompiledDocComment) -> Candidate? {
        for piece in doc.comments {
            let block = piece.text.hasPrefix("/**")
            let body = piece.text.dropFirst(3).dropLast(block ? 2 : 0)
            for raw in body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                let stripped = raw.drop(while: { $0 == " " })
                let content = block && stripped.first == "*" ? stripped.dropFirst() : raw
                let heading = content.drop(while: { $0 == " " })
                let text = heading.trimmingCharacters(in: .whitespaces)
                if text.contains("```") || text.contains("~~~") || introducesExample(text) {
                    return nil
                }
                guard text.hasPrefix("## "), content[..<heading.startIndex].count >= 4 else { continue }
                let title = String(text.dropFirst(3))
                guard configuration.expectedSections.contains(title),
                      title.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }) else { continue }
                let end = heading.startIndex
                let start = piece.text.index(end, offsetBy: -4)
                var replacement = piece.text
                replacement.removeSubrange(start..<end)
                let offset = piece.text[..<end].utf8.count
                let position = piece.start.advanced(by: offset)
                return Candidate(title: title, piece: piece, replacement: replacement, position: position)
            }
        }
        return nil
    }

    private func introducesExample(_ line: String) -> Bool {
        let words = line.lowercased().split { !$0.isLetter }
        return words.contains { ["example", "examples", "sample", "snippet", "beispiel", "beispiele"].contains($0) }
    }
}

private extension DocCIndentedSectionHeadingRule {
    struct Candidate {
        let title: String
        let piece: CompiledDocComment.Piece
        let replacement: String
        let position: AbsolutePosition

        func becomesHeading(_ before: String, _ after: String) -> Bool {
            let section = "</Abstract><Discussion>"
            let code = section + "<CodeListing language=\"swift\"><zCodeLineNumbered><![CDATA[## " +
                title + "]]></zCodeLineNumbered>"
            let heading = section + "<rawHTML><![CDATA[<h2>]]></rawHTML>" + title +
                "<rawHTML><![CDATA[</h2>]]></rawHTML>"
            for ending in ["</CodeListing>", "<zCodeLineNumbered></zCodeLineNumbered></CodeListing>"] {
                guard let block = before.range(of: code + ending) else { continue }
                let expected = before.replacingCharacters(in: block, with: heading)
                if expected.utf8.elementsEqual(after.utf8) {
                    return true
                }
            }
            return false
        }
    }
}
