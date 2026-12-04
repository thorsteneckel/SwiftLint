import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCEmptyHeadingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_empty_heading",
        name: "DocC Empty Heading",
        description: "Review a lone DocC heading without following documentation",
        rationale: """
            This optional project-style advisory reports a nonlocal function whose only documentation line is a
            simple `/// ## Heading` directly before the declaration. The heading must start with an ASCII letter
            and otherwise contain only ASCII letters, digits, spaces, hyphens, or selected punctuation. The finding
            is on the documentation line: `disable:next` before that line suppresses it, while `disable:this` on the
            following function line does not. A function inside a type can be checked; local functions are excluded.

            This narrow written form is not a general Markdown or DocC section parser. Multiple documentation
            lines, block documentation, markup, non-ASCII headings, attributes, conditional-compilation and macro
            enclosing contexts, and malformed declarations are excluded. The check cannot establish documentation
            inherited from elsewhere or the author's intent. It offers no automatic correction or deletion.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Summary.\n/// ## Details\nfunc work() {}",
            "/// ## Details\n/// More text.\nfunc work() {}",
            "/// ## Details\n///\nfunc work() {}",
            "/** ## Details */\nfunc work() {}",
            "/// # Details\nfunc work() {}",
            "/// ### Details\nfunc work() {}",
            "/// ## Détails\nfunc work() {}",
            "/// ## Details\n@MainActor func work() {}",
            "func outer() {\n/// ## Details\nfunc inner() {}\n}",
        ]),
        triggeringExamples: #examples([
            "↓/// ## Details\nfunc work() {}",
            "↓/// ## Examples\nprivate func work() {}",
        ])
    )
}

private extension DocCEmptyHeadingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, !hasExcludedAncestor(node),
                  let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = matchingHeading(in: first.leadingTrivia, startingAt: first.position) else { return }
            violations.append(position)
        }

        private func matchingHeading(in trivia: Trivia, startingAt start: AbsolutePosition) -> AbsolutePosition? {
            var offset = start
            var heading: AbsolutePosition?
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment):
                    guard heading == nil, isSimpleHeading(comment) else { return nil }
                    heading = offset
                case .docBlockComment:
                    return nil
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if heading != nil {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    if heading != nil {
                        return nil
                    }
                }
            }
            return lineBreaks == 1 ? heading : nil
        }

        private func isSimpleHeading(_ comment: String) -> Bool {
            guard comment.hasPrefix("/// ## ") else { return false }
            let text = comment.dropFirst(7).utf8
            guard let first = text.first, isASCIILetter(first), text.last != 32 else { return false }
            return text.allSatisfy {
                isASCIILetter($0) || (48...57).contains($0) || [32, 33, 39, 44, 45, 46, 58, 59, 63].contains($0)
            }
        }

        private func isASCIILetter(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if let item = current.as(CodeBlockItemSyntax.self),
                   item.parent?.parent?.is(SourceFileSyntax.self) != true {
                    return true
                }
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
