import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocCOuterWhitespaceRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_outer_whitespace",
        name: "DocC Outer Whitespace",
        description: "Remove surplus padding when the rendered documentation summary stays the same",
        rationale: """
            A single-line documentation comment normally has one space after its delimiter and, for a block
            comment, one before its closing delimiter. The analyzer compares the compiler's rendered documentation
            before and after removing surplus spaces. It checks the same declaration in both versions.

            The rule preserves indented code, multiline paragraphs, Markdown hard breaks, list indentation,
            and interior whitespace. It offers a diagnostic without rewriting documentation.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            """
            /// Reads the value.
            public func read() {}
            """,
        ]),
        triggeringExamples: #examples([
            """
            /// ↓ Reads the value.
            public func read() {}
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        return CompiledDocComment.attached(in: file).compactMap { doc in
            guard let piece = doc.comments.onlyElement, let edit = padding(in: piece.text),
                  doc.verify(replacing: piece, with: edit.replacement, in: file, arguments: compilerArguments,
                             comparing: { $0.utf8.elementsEqual($1.utf8) }) else { return nil }
            let position = piece.start.advanced(by: edit.offset)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private func padding(in text: String) -> (replacement: String, offset: Int)? {
        let block = text.hasPrefix("/**")
        let body = text.dropFirst(3).dropLast(block ? 2 : 0)
        guard !body.contains(where: \.isNewline), !body.contains("\t") else { return nil }
        let leading = body.prefix { $0 == " " }.count
        let trailing = body.reversed().prefix { $0 == " " }.count
        guard leading <= 4, block || trailing < 2, leading > 1 || trailing > (block ? 1 : 0),
              let first = body.firstIndex(where: { $0 != " " }), let last = body.lastIndex(where: { $0 != " " }),
              body[first].isLetter || body[first].isNumber else { return nil }
        let content = body[first...last]
        guard content.allSatisfy({ $0.isLetter || $0.isNumber || " .,!?’'-".contains($0) }) else { return nil }
        let prefix = block ? "/**" : "///"
        let suffix = block ? "*/" : ""
        let after = min(leading, 1)
        let before = min(trailing, block ? 1 : 0)
        let replacement = prefix + String(repeating: " ", count: after) + content +
            String(repeating: " ", count: before) + suffix
        let offset = leading > 1 ? 4 : 3 + leading + content.utf8.count + before
        return (replacement, offset)
    }
}
