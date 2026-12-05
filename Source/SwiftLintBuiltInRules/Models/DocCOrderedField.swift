import Foundation
import SwiftLintCore
import SwiftSyntax

struct DocCOrderedField {
    typealias Field = PublicDocCFieldOrderConfiguration.Field

    private static let marker = "SwiftLintDocumentationFieldProbe"

    let field: Field
    let position: AbsolutePosition
    private let piece: CompiledDocComment.Piece
    private let insertion: Int

    static func candidates(in doc: CompiledDocComment) -> [Self] {
        doc.lines.compactMap { line in
            guard line.text.hasPrefix("- "), let colon = line.text.firstIndex(of: ":") else { return nil }
            let label = line.text[line.text.index(line.text.startIndex, offsetBy: 2)..<colon]
            let field: Field
            switch label {
            case "Returns": field = .returns
            case "Throws": field = .throws
            case "Parameters": return nil
            default:
                // Singular parameter fields and items inside a Parameters list are verified in the rendered XML.
                guard !label.isEmpty else { return nil }
                field = .parameters
            }
            let position = line.contentStart
            let offset = position.utf8Offset
            guard let piece = doc.comments.first(where: {
                ($0.start.utf8Offset..<($0.start.utf8Offset + $0.text.utf8.count)).contains(offset)
            }) else { return nil }
            let prefix = line.text[...colon].utf8
            let relative = offset - piece.start.utf8Offset
            guard piece.text.utf8.dropFirst(relative).starts(with: prefix) else { return nil }
            return Self(field: field, position: position, piece: piece, insertion: relative + prefix.count)
        }
    }

    static func firstInversion(in fields: [Self], order: [Field]) -> Self? {
        var highest = -1
        for field in fields {
            guard let index = order.firstIndex(of: field.field) else { return nil }
            if index < highest {
                return field
            }
            highest = index
        }
        return nil
    }

    func verified(in doc: CompiledDocComment, file: SwiftLintFile, arguments: [String]) -> Bool {
        guard !file.contents.contains(Self.marker) else { return false }
        var bytes = Array(piece.text.utf8)
        bytes.insert(contentsOf: (" " + Self.marker).utf8, at: insertion)
        guard let replacement = String(bytes: bytes, encoding: .utf8) else { return false }
        return doc.verify(replacing: piece, with: replacement, in: file, arguments: arguments) { _, after in
            switch field {
            case .throws: return after.contains("<ThrowsDiscussion><Para>" + Self.marker)
            case .returns: return after.contains("<ResultDiscussion><Para>" + Self.marker)
            case .parameters:
                guard let start = after.range(of: "<Parameters>"), let end = after.range(of: "</Parameters>"),
                      start.upperBound <= end.lowerBound else { return false }
                return after[start.upperBound..<end.lowerBound].contains("<Discussion><Para>" + Self.marker)
            }
        }
    }
}
