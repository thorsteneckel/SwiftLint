import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCRedundantFunctionIntroductionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_redundant_function_introduction",
        name: "DocC Redundant Function Introduction",
        description: "Start a simple English function summary with the action it describes",
        rationale: """
            An English API summary such as “This function returns a copy.” can begin directly with “Returns a copy.” \
            This opt-in advisory checks directly attached line documentation on functions and methods. It recognizes \
            common action verbs in a single, plain summary line. More complex prose, comparisons, Markdown \
            formatting and other languages often need their original wording. Authors decide how to edit the summary.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Returns a copy.\nfunc copy() {}",
            "/// This object returns a copy.\nfunc copy() {}",
            "/// This function returns a copy, unlike the default implementation.\nfunc copy() {}",
            "/// Diese Funktion gibt eine Kopie zurück.\nfunc copy() {}",
            "/// `This function returns a copy.`\nfunc copy() {}",
            "/// More details.\n///\n/// This function returns a copy.\nfunc copy() {}",
            "/// This function returns a copy.\n\nfunc copy() {}",
        ]),
        triggeringExamples: #examples([
            "/// ↓This function returns a copy.\nfunc copy() {}",
            "struct Store {\n    /// ↓This method saves the record.\n    func save() {}\n}",
        ])
    )
}

private extension DocCRedundantFunctionIntroductionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !sequence(first: Syntax(node), next: \.parent).contains(where: { $0.is(CodeBlockSyntax.self) }),
                  let token = node.firstToken(viewMode: .sourceAccurate),
                  let summary = attachedSummary(before: token) else { return }
            let subject = node.parent?.is(MemberBlockItemSyntax.self) == true ? "This method " : "This function "
            guard summary.text.hasPrefix(subject), startsWithSimpleAction(summary.text.dropFirst(subject.count)) else {
                return
            }
            violations.append(summary.position)
        }

        private func attachedSummary(before token: TokenSyntax) -> (text: Substring, position: AbsolutePosition)? {
            var position = token.positionAfterSkippingLeadingTrivia
            var lineBreaks = 0
            var lines: [(text: Substring, position: AbsolutePosition)] = []
            scan: for piece in token.leadingTrivia.reversed() {
                position = position.advanced(by: -piece.sourceLength.utf8Length)
                switch piece {
                case .spaces, .tabs:
                    break
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    lineBreaks += count
                    if lineBreaks > 1 {
                        break scan
                    }
                case let .docLineComment(comment) where lineBreaks == 1:
                    let body = comment.dropFirst(3)
                    let text = body.first == " " ? body.dropFirst() : body
                    lines.append((text, position.advanced(by: comment[..<text.startIndex].utf8.count)))
                    lineBreaks = 0
                case .docBlockComment:
                    return nil
                default:
                    break scan
                }
            }
            let paragraph = lines.reversed().drop(while: { $0.text.allSatisfy(\.isWhitespace) })
                .prefix(while: { !$0.text.allSatisfy(\.isWhitespace) })
            return paragraph.count == 1 ? paragraph.first : nil
        }

        private static let verbs: Set<Substring> = [
            "calculates",
            "computes",
            "converts",
            "creates",
            "loads",
            "reads",
            "removes",
            "returns",
            "saves",
            "sends",
            "stores",
            "updates",
            "writes",
        ]

        private static let comparisons: Set<String> = [
            "unlike",
            "whereas",
            "while",
            "but",
            "instead",
            "other",
            "contrast",
            "compared",
        ]

        private func startsWithSimpleAction(_ text: Substring) -> Bool {
            let words = text.split(separator: " ")
            guard words.count >= 2, Self.verbs.contains(words[0]) else { return false }
            let sentence = text.last == "." ? text.dropLast() : text
            return sentence.allSatisfy { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" } &&
                !sentence.split(separator: " ").contains { Self.comparisons.contains($0.lowercased()) }
        }
    }
}
