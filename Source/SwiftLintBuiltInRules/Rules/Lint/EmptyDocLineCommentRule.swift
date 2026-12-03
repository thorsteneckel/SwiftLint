import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptyDocLineCommentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_doc_line_comment",
        name: "Empty Doc Line Comment",
        description: "Review empty documentation line comment groups on declarations",
        rationale: """
            This optional advisory checks a contiguous group of `///` documentation line comments immediately
            before the first token of a syntactic declaration. It reports one finding when every line contains
            only whitespace after `///`. A group requires exactly one physical line break between adjacent
            comment lines and between the last comment and declaration. Empty `///` lines in a group with
            content are therefore permitted as paragraph separators.

            Documentation block comments and directly adjacent mixed block/line documentation groups are
            skipped, as are slash banners, separated or orphaned comments, conditional compilation branches,
            macro declarations and malformed declarations.
            Declarations in local scopes and in macro or attribute argument closures are still checked, and a
            local finding can overlap `local_doc_comment`. The rule does not resolve macro expansion, determine
            whether documentation is inherited or supplied externally, or judge whether nonempty documentation
            is meaningful. It makes no automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "/// Description\nfunc work() {}",
            "///\n/// Description\nfunc work() {}",
            "/// Description\n///\n/// Details\nfunc work() {}",
            "/** */\nfunc work() {}",
            "/** Description. */\n///\nfunc work() {}",
            "///\n/** Description. */\nfunc work() {}",
            "////\nfunc work() {}",
            "///\n\nfunc work() {}",
            "///\n// explanation\nfunc work() {}",
            "///\n#if DEBUG\nfunc work() {}\n#endif",
            "#if DEBUG\n///\nfunc work() {}\n#endif",
            "///\n@freestanding(expression)\nmacro value() -> Int = #externalMacro(module: \"M\", type: \"T\")",
            "///",
            "let text = \"///\"",
        ]),
        triggeringExamples: #examples([
            "↓///\nfunc work() {}",
            "↓/// \n///\t\nstruct Example {}",
            "↓///\n@available(*, deprecated)\nfunc work() {}",
            "↓///\r\nfunc work() {}",
            "↓///\rfunc work() {}",
        ])
    )
}

private extension EmptyDocLineCommentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ token: TokenSyntax) {
            guard token.presence == .present, let declaration = owningDeclaration(of: token),
                  !declaration.hasError, !isInConditionalCompilation(declaration),
                  !declaration.is(IfConfigDeclSyntax.self), !declaration.is(MacroDeclSyntax.self),
                  !declaration.is(MacroExpansionDeclSyntax.self),
                  declaration.firstToken(viewMode: .sourceAccurate)?.id == token.id,
                  let position = emptyGroupPosition(in: token.leadingTrivia, startingAt: token.position) else {
                return
            }
            violations.append(position)
        }

        private func owningDeclaration(of token: TokenSyntax) -> DeclSyntax? {
            var ancestor = token.parent
            while let current = ancestor {
                if let declaration = current.as(DeclSyntax.self) {
                    return declaration
                }
                ancestor = current.parent
            }
            return nil
        }

        private func isInConditionalCompilation(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }

        private func emptyGroupPosition(in trivia: Trivia, startingAt start: AbsolutePosition) -> AbsolutePosition? {
            var offset = start
            var groupStart: AbsolutePosition?
            var inGroup = false
            var hasDocBlock = false
            var onlyWhitespace = true
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment) where !comment.hasPrefix("////"):
                    if !inGroup || lineBreaks > 1 {
                        groupStart = nil
                        hasDocBlock = false
                        onlyWhitespace = true
                    }
                    inGroup = true
                    if groupStart == nil {
                        groupStart = offset
                    }
                    onlyWhitespace = onlyWhitespace && comment.dropFirst(3).allSatisfy(\.isWhitespace)
                    lineBreaks = 0
                case .docBlockComment:
                    if !inGroup || lineBreaks > 1 {
                        groupStart = nil
                        onlyWhitespace = true
                    }
                    inGroup = true
                    hasDocBlock = true
                    lineBreaks = 0
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if inGroup {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    groupStart = nil
                    inGroup = false
                    hasDocBlock = false
                    onlyWhitespace = true
                    lineBreaks = 0
                }
            }
            return !hasDocBlock && onlyWhitespace && lineBreaks == 1 ? groupStart : nil
        }
    }
}
