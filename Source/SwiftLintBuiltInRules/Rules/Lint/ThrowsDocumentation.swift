import Foundation
import SwiftSyntax

/// Reads the directly attached DocC comment and its top-level Throws field.
struct ThrowsDocumentation {
    let field: String?

    init?(trivia: Trivia) {
        var groups = [[String]]()
        var newlines = 0
        scan: for piece in trivia.reversed() {
            switch piece {
            case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                newlines += count
                if newlines > 1 {
                    break scan
                }
            case .spaces, .tabs:
                break
            case let .docLineComment(comment):
                let line = comment.dropFirst(3)
                groups.append([String(line.first == " " ? line.dropFirst() : line)])
                newlines = 0
            case let .docBlockComment(comment):
                groups.append(Self.blockLines(comment))
                newlines = 0
            default:
                break scan
            }
        }
        guard !groups.isEmpty else { return nil }
        field = Self.throwsField(in: groups.reversed().flatMap(\.self))
    }

    var explicitErrorName: String? {
        guard let field, field.hasPrefix("`") else { return nil }
        let ticks = field.prefix { $0 == "`" }
        guard ticks.count <= 2 else { return nil }
        let remaining = field.dropFirst(ticks.count)
        guard let end = remaining.range(of: ticks) else { return nil }
        let name = remaining[..<end.lowerBound]
        let suffix = remaining[end.upperBound...]
        guard !name.isEmpty, suffix.isEmpty || suffix == "." || suffix.hasPrefix(":") ||
            suffix.hasPrefix(" if ") || suffix.hasPrefix(" when ") else { return nil }
        return String(name)
    }

    private static func blockLines(_ comment: String) -> [String] {
        let body = comment.dropFirst(3).dropLast(2)
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        guard let first = lines.first else { return [] }
        let continuation = lines.dropFirst()
        let indentation = continuation.filter { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.prefix(while: \.isWhitespace).count }.min() ?? 0
        let normalized = continuation.map { $0.dropFirst(indentation) }
        let starred = normalized.filter { !$0.isEmpty }.allSatisfy { $0.hasPrefix("*") }
        return [String(first.drop(while: \.isWhitespace))] + normalized.map { line in
            guard starred, line.hasPrefix("*") else { return String(line) }
            let rest = line.dropFirst()
            return String(rest.first == " " ? rest.dropFirst() : rest)
        }
    }

    private static func throwsField(in lines: [String]) -> String? {
        var fence: Substring?
        var fields = [String]()
        var inField = false
        var inHTMLComment = false
        for line in lines {
            let text = line.drop(while: \.isWhitespace)
            let indentation = line.count - text.count
            let marker = text.prefix { $0 == text.first }
            if let delimiter = fence {
                if indentation < 4, marker.first == delimiter.first, marker.count >= delimiter.count,
                   text.dropFirst(marker.count).allSatisfy(\.isWhitespace) {
                    fence = nil
                }
                continue
            }
            if inHTMLComment || text.hasPrefix("<!--") {
                inHTMLComment = !text.contains("-->")
                continue
            }
            if indentation < 4, marker.count >= 3, marker.first == "`" || marker.first == "~" {
                fence = marker
                inField = false
            } else if indentation == 0, let bullet = text.first, "-*+".contains(bullet),
                      text.dropFirst().lowercased().hasPrefix(" throws:") {
                fields.append(text.dropFirst(9).trimmingCharacters(in: .whitespaces))
                inField = true
            } else if inField, indentation >= 2, !text.isEmpty {
                fields[fields.count - 1] += " " + text
            } else if !text.isEmpty {
                inField = false
            }
        }
        guard !fields.isEmpty else { return nil }
        return fields.joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }
}
