import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCReturnBeforeParameterRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_return_before_parameter",
        name: "DocC Return Before Parameter",
        description: "Review a simple parameter field immediately following a return field",
        rationale: """
            This optional style advisory checks a directly attached group of two or three documentation line
            comments on a function. After an optional single plain summary line, it reports an exact single-line
            `- Parameter name: description` field immediately following an exact single-line `- Returns:` field.
            Field text must be simple ASCII prose and the parameter name a simple ASCII identifier. The finding
            is located on the parameter documentation line.

            Teams may prefer parameters before return values, but this is not a universal DocC requirement. This
            narrow spelling-based check does not parse general Markdown or DocC, validate names or descriptions,
            handle all documentation sections, or provide full parity with another language's rule. Longer or
            separated comment groups, block documentation, blank lines, markup, code fences, nested lists,
            multiline descriptions, attributes, enclosing conditional compilation or macro contexts, local
            functions, and malformed declarations are skipped. The rule does not reorder or modify comments.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Summary.\n/// - Parameter x: A number.\n/// - Returns: A value.\nfunc f(_ x: Int) -> Int { x }",
            "/// - Returns: A value.\nfunc f() -> Int { 1 }",
            "/// - Returns: A value.\n/// - Parameter x: A number.\n/// More details.\nfunc f(_ x: Int) -> Int { x }",
            "/// - Returns: A value.\n///\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
            "/// - Returns: `value`.\n/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
            "/// - Returns: A value.\n/// - Parameter x: A number.\n@MainActor func f(_ x: Int) -> Int { x }",
        ]),
        triggeringExamples: #examples([
            "/// - Returns: A value.\n↓/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
            "/// Summary.\n/// - Returns: A value.\n↓/// - Parameter x: A number.\nfunc f(_ x: Int) -> Int { x }",
        ])
    )
}

private extension DocCReturnBeforeParameterRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, !hasExcludedAncestor(node),
                  let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = matchingComment(in: first.leadingTrivia, startingAt: first.position) else { return }
            violations.append(position)
        }

        private func matchingComment(in trivia: Trivia, startingAt start: AbsolutePosition) -> AbsolutePosition? {
            var offset = start
            var comments: [(text: String, position: AbsolutePosition)] = []
            var hasDocBlock = false
            var inGroup = false
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment) where !comment.hasPrefix("////"):
                    if !inGroup || lineBreaks > 1 {
                        comments = []
                        hasDocBlock = false
                    }
                    comments.append((comment, offset))
                    inGroup = true
                    lineBreaks = 0
                case .docBlockComment:
                    if !inGroup || lineBreaks > 1 {
                        comments = []
                    }
                    hasDocBlock = true
                    inGroup = true
                    lineBreaks = 0
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if inGroup {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    comments = []
                    hasDocBlock = false
                    inGroup = false
                    lineBreaks = 0
                }
            }
            guard inGroup, !hasDocBlock, lineBreaks == 1 else { return nil }
            return matchingField(in: comments)
        }

        private func matchingField(in comments: [(text: String, position: AbsolutePosition)]) -> AbsolutePosition? {
            guard (2...3).contains(comments.count) else { return nil }
            if comments.count == 3, !isSummary(comments[0].text) {
                return nil
            }
            let returnLine = comments[comments.count - 2].text
            let parameterLine = comments[comments.count - 1]
            guard let returnText = returnLine.stripPrefix("/// - Returns: "), isSimpleText(returnText),
                  let parameter = parameterLine.text.stripPrefix("/// - Parameter "),
                  let separator = parameter.firstIndex(of: ":") else { return nil }
            let name = parameter[..<separator]
            let suffix = parameter[parameter.index(after: separator)...]
            guard suffix.first == " ", isSimpleIdentifier(name), isSimpleText(suffix.dropFirst()) else { return nil }
            return parameterLine.position
        }

        private func isSummary(_ comment: String) -> Bool {
            guard let text = comment.stripPrefix("/// ") else { return false }
            return isSimpleText(text)
        }

        private func isSimpleIdentifier(_ name: Substring) -> Bool {
            guard name != "_", let first = name.utf8.first,
                  isASCIIAlphabetic(first) || first == 95 else { return false }
            return name.utf8.dropFirst().allSatisfy { isASCIIAlphabetic($0) || (48...57).contains($0) || $0 == 95 }
        }

        private func isSimpleText(_ text: Substring) -> Bool {
            guard let first = text.utf8.first, isASCIIAlphabetic(first) || (48...57).contains(first) else {
                return false
            }
            return text.utf8.allSatisfy {
                isASCIIAlphabetic($0) || (48...57).contains($0) || [32, 33, 39, 44, 45, 46, 58, 59, 63].contains($0)
            }
        }

        private func isASCIIAlphabetic(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) ||
                    current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(AccessorBlockSyntax.self) ||
                    current.is(ClosureExprSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}

private extension String {
    func stripPrefix(_ prefix: String) -> Substring? {
        guard hasPrefix(prefix) else { return nil }
        return dropFirst(prefix.count)
    }
}
