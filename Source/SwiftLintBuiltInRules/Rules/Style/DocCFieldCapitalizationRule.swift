import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCFieldCapitalizationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_field_capitalization",
        name: "DocC Field Capitalization",
        description: "Use the documented spelling of the Parameter, Parameters, Returns, and Throws fields",
        rationale: """
            Swift documentation field names are case-insensitive. This optional style rule recommends the spelling
            used in the Swift documentation reference for top-level fields on functions, initializers, and subscripts.
            It leaves headings, localized prose, nested lists, and Markdown code examples alone.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// - Parameter name: The name.\n/// - Returns: A greeting.\nfunc greet(_ name: String) -> String {}",
            "/// ## returns\n/// - Rückgabe: Ein Wert.\nfunc answer() -> Int {}",
            "/// - Parameters:\n///   - returns: A parameter named returns.\nfunc f(returns: Int) {}",
            "/// Example:\n///\n/// ```swift\n/// - returns: sample\n/// ```\nfunc f() {}",
            "/// - returns: detached\n\nfunc f() {}",
            "/// > - returns: quoted field\nfunc f() {}",
            "///     - returns: indented code\nfunc f() {}",
        ]),
        triggeringExamples: #examples([
            "/// - ↓returns: A greeting.\nfunc greet() -> String {}",
            "/// - ↓PARAMETER name: The name.\nfunc greet(_ name: String) {}",
            "/** - ↓throws: A parsing error. */\nfunc parse() throws {}",
            "/**\n * Summary.\n * - ↓parameters:\n *   - x: Value.\n */\nfunc f(x: Int) {}",
            "/// ~~~swift\n/// - returns: sample\n/// ~~~\n/// - ↓RETURNS: Result.\nfunc f() -> Int { 42 }",
        ])
    )
}

private extension DocCFieldCapitalizationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) { check(node) }

        override func visitPost(_ node: InitializerDeclSyntax) { check(node) }

        override func visitPost(_ node: SubscriptDeclSyntax) { check(node) }

        private func check(_ declaration: some DeclSyntaxProtocol) {
            let lines = declaration.attachedDocLines
            // Embedded HTML and DocC directives can introduce their own content containers.
            guard !lines.contains(where: { $0.trimmed.hasPrefix("<") || $0.trimmed.hasPrefix("@") }) else { return }
            var fence: Substring?
            for line in lines {
                if let delimiter = line.fence {
                    if let open = fence {
                        if delimiter.first == open.first, delimiter.count >= open.count,
                           line.trimmed.dropFirst(delimiter.count).allSatisfy(\.isWhitespace) {
                            fence = nil
                        }
                    } else {
                        fence = delimiter
                    }
                } else if fence == nil, let position = line.misspelledField {
                    violations.append(position)
                }
            }
        }
    }
}

private extension DeclSyntaxProtocol {
    var attachedDocLines: [DocLine] {
        var lines = [DocLine]()
        var offset = position
        var newlines = 0
        for piece in leadingTrivia {
            defer { offset += piece.sourceLength }
            switch piece {
            case let .docLineComment(comment) where !comment.hasPrefix("////"):
                let content = comment.dropFirst(3).droppingOneSpace
                lines.append(DocLine(content: content, start: offset))
                newlines = 0
            case let .docBlockComment(comment) where !comment.hasPrefix("/***"):
                lines.append(contentsOf: DocLine.block(comment, start: offset))
                newlines = 0
            case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                newlines += count
                if newlines > 1 {
                    lines.removeAll()
                }
            case .spaces, .tabs: break
            default: lines.removeAll()
            }
        }
        return lines
    }
}

private struct DocLine {
    let content: Substring
    let start: AbsolutePosition

    var trimmed: Substring { content.drop(while: \.isWhitespace) }

    var fence: Substring? {
        let indent = content.prefix(while: \.isWhitespace)
        guard indent.count <= 3, indent.allSatisfy({ $0 == " " }),
              let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let delimiter = trimmed.prefix { $0 == marker }
        return delimiter.count >= 3 ? delimiter : nil
    }

    var misspelledField: AbsolutePosition? {
        guard content.hasPrefix("- ") else { return nil }
        let spelling = content.dropFirst(2).prefix { $0.isASCII && $0.isLetter }
        let suffix = content[spelling.endIndex...]
        let canonical: String
        switch spelling.lowercased() {
        case "parameter":
            guard suffix.first == " ", let colon = suffix.firstIndex(of: ":") else { return nil }
            let name = suffix[suffix.index(after: suffix.startIndex)..<colon]
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "`" })
            else { return nil }
            canonical = "Parameter"
        case "parameters": canonical = "Parameters"
        case "returns": canonical = "Returns"
        case "throws": canonical = "Throws"
        default: return nil
        }
        guard spelling != canonical, canonical == "Parameter" || suffix.first == ":" else { return nil }
        return start.advanced(by: content.base[..<spelling.startIndex].utf8.count)
    }

    static func block(_ comment: String, start: AbsolutePosition) -> [Self] {
        let body = comment.dropFirst(3).dropLast(2)
        let raw = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        let subsequent = raw.dropFirst().filter { !$0.allSatisfy(\.isWhitespace) }
        let indent = subsequent.map { $0.prefix(while: \.isWhitespace).count }.min() ?? 0
        let decorated = !subsequent.isEmpty && subsequent.allSatisfy { $0.dropFirst(indent).first == "*" }
        return raw.enumerated().map { index, text in
            var content = index == 0 ? text.droppingOneSpace : text.dropFirst(indent)
            if index > 0, decorated, content.first == "*" {
                content = content.dropFirst().droppingOneSpace
            }
            return Self(content: content, start: start)
        }
    }
}

private extension Substring {
    var droppingOneSpace: Substring { first == " " ? dropFirst() : self }
}
