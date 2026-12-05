import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Pairs a declaration's attached trivia with the documentation markup rendered by the Swift compiler.
struct CompiledDocComment {
    struct Piece {
        let text: String
        let start: AbsolutePosition
    }

    let name: TokenSyntax
    let comments: [Piece]

    static func attached(in file: SwiftLintFile) -> [Self] {
        file.syntaxTree.tokens(viewMode: .sourceAccurate).compactMap { token in
            var comments = [Piece]()
            var offset = token.positionAfterSkippingLeadingTrivia
            var newlines = 0
            scan: for piece in token.leadingTrivia.reversed() {
                offset = offset.advanced(by: -piece.sourceLength.utf8Length)
                switch piece {
                case .spaces, .tabs: break
                case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                    newlines += count
                    if newlines > 1 {
                        break scan
                    }
                case let .docLineComment(text) where !text.hasPrefix("////"),
                     let .docBlockComment(text) where !text.hasPrefix("/***"):
                    comments.append(Piece(text: text, start: offset))
                    newlines = 0
                default: break scan
                }
            }
            guard !comments.isEmpty else { return nil }
            let ancestors = sequence(first: Syntax(token), next: \.parent)
            guard let declaration = ancestors.lazy.compactMap({ $0.as(DeclSyntax.self) }).first,
                  declaration.firstToken(viewMode: .sourceAccurate)?.id == token.id else { return nil }
            let binding = declaration.as(VariableDeclSyntax.self)?.bindings.onlyElement
            let name = declaration.asProtocol((any NamedDeclSyntax).self)?.name ??
                binding?.pattern.as(IdentifierPatternSyntax.self)?.identifier ??
                declaration.as(InitializerDeclSyntax.self)?.initKeyword ??
                declaration.as(SubscriptDeclSyntax.self)?.subscriptKeyword
            return name.map { Self(name: $0, comments: comments.reversed()) }
        }
    }

    func markup(in path: URL, arguments: [String]) -> String? {
        Self.rendered(at: name.positionAfterSkippingLeadingTrivia.utf8Offset, in: path, arguments: arguments)?.markup
    }

    func verify(
        replacing piece: Piece,
        with replacement: String,
        in file: SwiftLintFile,
        arguments: [String],
        comparing agrees: (String, String) -> Bool
    ) -> Bool {
        guard let path = file.path else { return false }
        let nameOffset = name.positionAfterSkippingLeadingTrivia.utf8Offset
        guard let original = Self.rendered(at: nameOffset, in: path, arguments: arguments) else { return false }
        var bytes = Array(file.contents.utf8)
        let start = piece.start.utf8Offset
        let end = start + piece.text.utf8.count
        guard end <= nameOffset else { return false }
        bytes.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        let newOffset = nameOffset + replacement.utf8.count - piece.text.utf8.count
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            guard let updated = Self.rendered(at: newOffset, in: virtual, arguments: inputs),
                  original.usr == updated.usr else { return false }
            return agrees(original.markup, updated.markup)
        }
    }

    private static func rendered(at offset: Int, in path: URL, arguments: [String]) -> (usr: String, markup: String)? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let response = try? request.sendIfNotDisabled(), let usr = response["key.usr"] as? String,
              let xml = response["key.doc.full_as_xml"] as? String, let start = xml.range(of: "<CommentParts>"),
              let end = xml.range(of: "</CommentParts>", options: .backwards), start.upperBound <= end.lowerBound else {
            return nil
        }
        return (usr, String(xml[start.upperBound..<end.lowerBound]))
    }
}
