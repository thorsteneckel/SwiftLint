import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCHeadingWithoutBlankLineRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_heading_without_blank_line",
        name: "DocC Heading Without Blank Line",
        description: "Review a simple DocC heading immediately following a summary",
        rationale: """
            This optional style advisory checks exactly two documentation line comments directly attached to a
            nonlocal function: a single-line simple ASCII summary beginning with a letter, immediately followed
            by `/// ## ` and a simple ASCII heading. A `///` blank documentation line between the summary and
            heading is not reported.
            The finding is located on the heading documentation line.

            This is a narrow team convention, not a general Markdown or DocC parser or full parity with another
            language's section-spacing rule. Longer or separated comment groups, block documentation, markup,
            code fences, lists, indented content, other heading levels, non-ASCII text, attributes, enclosing
            conditional compilation or macro contexts, local functions, and malformed declarations are skipped.
            Inserting a blank line can change Markdown interpretation; the rule does not modify comments or
            offer an automatic correction. Empty documentation groups are a separate concern.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Summary.\n///\n/// ## Details\nfunc work() {}",
            "/// Summary.\n\n/// ## Details\nfunc work() {}",
            "/// Summary.\n/// # Details\nfunc work() {}",
            "/// Summary.\n/// ### Details\nfunc work() {}",
            "/// Summary.\n/// ## Details\n/// More text.\nfunc work() {}",
            "/// ```swift\n/// ## Details\nfunc work() {}",
            "/// Summary.\n/// ## Details\n@MainActor func work() {}",
        ]),
        triggeringExamples: #examples([
            "/// Summary.\n↓/// ## Details\nfunc work() {}",
            "/// Performs a task.\n↓/// ## Examples\nprivate func work() {}",
        ])
    )
}

private extension DocCHeadingWithoutBlankLineRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, !hasExcludedAncestor(node),
                  let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = matchingHeading(in: first.leadingTrivia, startingAt: first.position) else { return }
            violations.append(position)
        }

        private func matchingHeading(in trivia: Trivia, startingAt start: AbsolutePosition) -> AbsolutePosition? {
            var offset = start
            var comments: [(text: String, position: AbsolutePosition)] = []
            var hasDocBlock = false
            var inGroup = false
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment) where !comment.hasPrefix("////"):
                    if !inGroup || lineBreaks > 1 {
                        comments = []
                        hasDocBlock = false
                    }
                    comments.append((comment, offset))
                    inGroup = true
                    lineBreaks = 0
                case .docBlockComment:
                    if !inGroup || lineBreaks > 1 {
                        comments = []
                    }
                    hasDocBlock = true
                    inGroup = true
                    lineBreaks = 0
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if inGroup {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    comments = []
                    hasDocBlock = false
                    inGroup = false
                    lineBreaks = 0
                }
            }
            guard inGroup, !hasDocBlock, lineBreaks == 1, comments.count == 2,
                  isSimpleSummary(comments[0].text),
                  isSimpleLine(comments[1].text, prefix: "/// ## ") else { return nil }
            return comments[1].position
        }

        private func isSimpleSummary(_ comment: String) -> Bool {
            guard comment.hasPrefix("/// "), let first = comment.dropFirst(4).utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) else { return false }
            return isSimpleLine(comment, prefix: "/// ")
        }

        private func isSimpleLine(_ comment: String, prefix: String) -> Bool {
            guard comment.hasPrefix(prefix) else { return false }
            let text = comment.dropFirst(prefix.count).utf8
            guard let first = text.first, isASCIIAlphanumeric(first), text.last != 32 else { return false }
            return text.allSatisfy {
                isASCIIAlphanumeric($0) || [32, 33, 39, 44, 45, 46, 58, 59, 63].contains($0)
            }
        }

        private func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) ||
                    current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(AccessorBlockSyntax.self) ||
                    current.is(ClosureExprSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
