import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineBeforeCommentGroupRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_before_comment_group",
        name: "Blank Line Before Comment Group",
        description: "Separate a simple explanatory comment group from the preceding statement",
        rationale: """
            This optional style advisory checks consecutive executable items in the same code block, closure, or
            implicit getter. It reports a group of ordinary full-line `//` comments immediately before the second
            item if the group immediately follows the first item without a blank line. The check does not infer
            which item the comments describe. A group is eligible only when each comment starts with `// ` or `//`
            and a tab, begins with a letter, ends in a period, and contains no colon. This narrow prose shape avoids
            many marker and directive forms, but projects with custom directives should configure exclusions.

            The check skips block and documentation comments, empty comments, recognized task, MARK, generation and
            formatting markers, mixed comment forms, inline comments, declarations, guard statements, comments
            before the first or after the last item, macros, attributes and malformed syntax. Conditional-compilation
            contexts and adjacent items containing directives are skipped; a separate `#if` elsewhere in the block
            does not suppress the check. Physical line breaks are counted as LF, CRLF or CR; only spaces and tabs
            are accepted as indentation. No automatic correction is provided. `comment_spacing` checks spacing
            after markers, and `vertical_whitespace` limits excessive blank lines.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() {\n    work()\n\n    // Explain the next action.\n    finish()\n}",
            "func f() {\n    // Explain the first action.\n    work()\n}",
            "func f() {\n    work() // Explain this action.\n    finish()\n}",
            "func f() {\n    work()\n    /// Explain a declaration.\n    finish()\n}",
            "func f() {\n    work()\n    // MARK: - Actions\n    finish()\n}",
            "func f() {\n    work()\n    // swiftlint marker.\n    finish()\n}",
            "func f() {\n    let x = 1\n    // Explain the next action.\n    finish()\n}",
            "func f() {\n    guard ready else { return }\n    // Explain the next action.\n    finish()\n}",
        ]),
        triggeringExamples: #examples([
            "func f() {\n    work()\n    ↓// Explain the next action.\n    finish()\n}",
            """
            func f() {
                work()
                ↓// Explain the next action.
                // Keep this group together.
                finish()
            }
            """,
            "func f() {\r\n    work()\r\n    ↓// Explain the next action.\r\n    finish()\r\n}",
        ])
    )
}

private extension BlankLineBeforeCommentGroupRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ items: CodeBlockItemListSyntax) {
            guard let owner = items.parent,
                  owner.is(CodeBlockSyntax.self) || owner.is(ClosureExprSyntax.self) ||
                    owner.is(AccessorBlockSyntax.self),
                  !owner.hasError, !hasExcludedAncestor(owner) else { return }
            for (previous, next) in zip(items, items.dropFirst()) {
                guard isEligible(previous), isEligible(next),
                      let position = firstComment(in: previous.trailingTrivia + next.leadingTrivia,
                                                  offset: previous.endPositionBeforeTrailingTrivia) else { continue }
                violations.append(position)
            }
        }

        private func isEligible(_ item: CodeBlockItemSyntax) -> Bool {
            guard !item.hasError, !item.item.is(GuardStmtSyntax.self) else { return false }
            switch item.item {
            case .decl:
                return false
            case .stmt, .expr:
                return !containsExcludedSyntax(Syntax(item))
            @unknown default:
                return false
            }
        }

        private func firstComment(in trivia: Trivia, offset: AbsolutePosition) -> AbsolutePosition? {
            var position = offset
            var first: AbsolutePosition?
            var newlines = 0
            for piece in trivia {
                switch piece {
                case .spaces, .tabs:
                    break
                case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                    newlines += count
                case let .lineComment(comment):
                    guard newlines == 1, isSimpleProse(comment) else { return nil }
                    if first == nil {
                        first = position
                    }
                    newlines = 0
                default:
                    return nil
                }
                position += piece.sourceLength
            }
            return newlines == 1 ? first : nil
        }

        private func isSimpleProse(_ comment: String) -> Bool {
            guard comment.hasPrefix("// ") || comment.hasPrefix("//\t") else { return false }
            let text = comment.dropFirst(2).trimmingCharacters(in: .whitespaces)
            guard text.hasSuffix("."), !text.contains(":"),
                  let first = text.unicodeScalars.first, CharacterSet.letters.contains(first) else { return false }
            let lower = text.lowercased()
            let excluded = [
                "mark",
                "todo",
                "fixme",
                "xxx",
                "swiftlint",
                "swiftformat",
                "swift-format",
                "clang-format",
                "sourcery",
                "codegen",
                "generated",
                "format",
                "lint",
                "nolint",
                "noinspection",
                "region",
                "endregion",
            ]
            return !excluded.contains { lower.hasPrefix($0) }
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(PoundSourceLocationSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) ||
                node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor: Syntax? = Syntax(node)
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
