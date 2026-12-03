import Foundation
import SwiftSyntax

// MARK: - CommandVisitor

/// Visits the source syntax tree to collect all SwiftLint-style comment commands.
final class CommandVisitor: SyntaxVisitor {
    private(set) var commands: [Command] = []
    let locationConverter: SourceLocationConverter
    private lazy var sourceLines = locationConverter.sourceLines

    init(locationConverter: SourceLocationConverter) {
        self.locationConverter = locationConverter
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: TokenSyntax) {
        collectCommands(in: node.leadingTrivia, offset: node.position)
        collectCommands(in: node.trailingTrivia, offset: node.endPositionBeforeTrailingTrivia)
    }

    private func collectCommands(in trivia: Trivia, offset: AbsolutePosition) {
        var position = offset
        for piece in trivia {
            switch piece {
            case .lineComment(let comment):
                guard let lower = comment.range(of: "swiftlint:")?.lowerBound.samePosition(in: comment.utf8) else {
                    break
                }
                let offset = comment.utf8.distance(from: comment.utf8.startIndex, to: lower)
                let location = locationConverter.location(for: position.advanced(by: offset))
                let line = sourceLines[location.line - 1]
                guard location.column > 0, location.column <= line.utf8.count,
                      let prefix = String(bytes: line.utf8.prefix(location.column - 1), encoding: .utf8) else {
                    break
                }
                // Region locations use one-based UTF-16 columns, while SwiftSyntax locations use UTF-8 bytes.
                let character = prefix.utf16.count + 1
                let commandString = String(comment[lower...])
                let command = Command(
                    commandString: commandString,
                    line: location.line,
                    range: character..<(character + commandString.utf16.count)
                )
                commands.append(command)
            default:
                break
            }
            position += piece.sourceLength
        }
    }
}
