import SwiftLintCore
import SwiftSyntax

extension UnicodeConfusableScanner {
    func findings(in tree: SourceFileSyntax, documentation: Bool) -> [ReasonedRuleViolation] {
        var result = [ReasonedRuleViolation]()
        for token in tree.tokens(viewMode: .sourceAccurate) {
            inspect(token.leadingTrivia, at: token.position)
            inspect(token.trailingTrivia, at: token.endPositionBeforeTrailingTrivia)
        }
        return result

        func inspect(_ trivia: Trivia, at start: AbsolutePosition) {
            var position = start
            for piece in trivia {
                defer { position += piece.sourceLength }
                switch (documentation, piece) {
                case let (true, .docLineComment(text)), let (true, .docBlockComment(text)),
                     let (false, .lineComment(text)), let (false, .blockComment(text)):
                    result += findings(in: text, at: position)
                default: break
                }
            }
        }
    }
}
