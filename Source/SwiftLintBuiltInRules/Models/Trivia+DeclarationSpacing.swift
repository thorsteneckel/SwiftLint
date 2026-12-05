import SwiftSyntax

extension Trivia {
    /// A blank source line separating declarations before the next declaration's documentation begins.
    var hasBlankLineBeforeDocumentation: Bool {
        var consecutiveNewlines = 0
        for piece in self {
            switch piece {
            case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                consecutiveNewlines += count
                if consecutiveNewlines >= 2 {
                    return true
                }
            case .spaces, .tabs:
                break
            case .docLineComment, .docBlockComment:
                return false
            default:
                consecutiveNewlines = 0
            }
        }
        return false
    }
}
