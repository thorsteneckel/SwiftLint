import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCSummaryCapitalizationRule: Rule {
    var configuration = ProseSentenceConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "docc_summary_capitalization",
        name: "DocC Summary Capitalization",
        description: "Capitalize the beginning of a prose sentence in a documentation summary",
        rationale: """
            Choose English (`language: en`) or German (`language: de`) to check the first paragraph attached
            to a declaration. The rule recognizes common sentence openings in plain prose. It preserves
            product names, code, Markdown elements, other writing systems and the author's choice of wording.
            Use `allowed_starts` for project-specific lowercase terms.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Returns the value.\nfunc value() {}",
            "/// iOS uses this setting.\nfunc setting() {}",
            "/// `returns` is a command.\nfunc usage() {}",
            "/// - Returns: the value.\nfunc returns() {}",
            "/// 日本語の概要です。\nstruct Summary {}",
            "/// the value remains available.\n\nfunc detached() {}",
            "/// Read this first.\n///\n/// this later paragraph stays unchanged.\nfunc read() {}",
        ]),
        triggeringExamples: #examples([
            "/// ↓returns the value.\nfunc value() {}",
            "/** ↓this creates an entry. */\nstruct Entry {}",
            "/// ↓the value\n/// remains available.\nlet value = 1",
        ])
    )
}

private extension DocCSummaryCapitalizationRule {
    typealias Line = (text: Substring, position: AbsolutePosition)

    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ token: TokenSyntax) {
            let ancestors = sequence(first: Syntax(token), next: \.parent)
            guard token.leadingTrivia.contains(where: {
                switch $0 {
                case .docLineComment, .docBlockComment: true
                default: false
                }
            }), let declaration = ancestors.lazy.compactMap({ $0.as(DeclSyntax.self) }).first,
                declaration.firstToken(viewMode: .sourceAccurate)?.id == token.id,
                !declaration.is(IfConfigDeclSyntax.self), !declaration.is(MacroExpansionDeclSyntax.self),
                !sequence(first: Syntax(declaration), next: \.parent).contains(where: { $0.is(CodeBlockSyntax.self) }),
                let summary = firstParagraph(before: token), configuration.hasLowercaseStart(summary.text) else {
                return
            }
            violations.append(summary.position)
        }

        private func firstParagraph(before token: TokenSyntax) -> (text: String, position: AbsolutePosition)? {
            var groups = [[Line]]()
            var position = token.positionAfterSkippingLeadingTrivia
            var newlines = 0
            scan: for piece in token.leadingTrivia.reversed() {
                position = position.advanced(by: -piece.sourceLength.utf8Length)
                switch piece {
                case .spaces, .tabs: break
                case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                    newlines += count
                    if newlines > 1 { break scan }
                case let .docLineComment(text) where !text.hasPrefix("////"):
                    groups.append([line(text.dropFirst(3), start: position)])
                    newlines = 0
                case let .docBlockComment(text) where !text.hasPrefix("/***"):
                    let content = text.dropFirst(3).dropLast(2)
                    let lines = content.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
                    groups.append(lines.map { raw in
                        let stripped = raw.drop(while: { $0 == " " || $0 == "\t" })
                        return line(stripped.first == "*" ? stripped.dropFirst() : raw, start: position)
                    })
                    newlines = 0
                default: break scan
                }
            }
            let paragraph = groups.reversed().joined().drop(while: { $0.text.allSatisfy(\.isWhitespace) })
                .prefix(while: { !$0.text.allSatisfy(\.isWhitespace) })
            guard let first = paragraph.first else { return nil }
            let text = paragraph.map { $0.text.reversed().drop(while: \.isWhitespace).reversed() }
                .map(String.init).joined(separator: " ")
            return (text, first.position)
        }

        private func line(_ raw: Substring, start: AbsolutePosition) -> Line {
            let text = raw.first == " " ? raw.dropFirst() : raw
            let offset = raw.base[..<text.startIndex].utf8.count
            return (text, start.advanced(by: offset))
        }
    }
}
