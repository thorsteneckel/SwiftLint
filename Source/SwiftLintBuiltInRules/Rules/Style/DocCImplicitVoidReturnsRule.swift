import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCImplicitVoidReturnsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_implicit_void_returns",
        name: "DocC Implicit Void Returns",
        description: "Review a simple return field on a public function without a return clause",
        rationale: """
            This optional project-style advisory reports an exact single-line `/// - Returns: ` field with simple
            ASCII prose directly attached to a function written with only the `public` modifier and no return
            clause. One simple summary line may precede the field. The function must have a body and no attributes,
            generic clauses, or effect specifiers. The finding is located on the return documentation line.

            A function with no return clause has an implicit Void result, but a return field may still explain
            useful completion behavior. This syntax-only check does not establish effective visibility or parse
            general Markdown or DocC. It skips explicit return types, missing documentation, initializers, local
            functions, surrounding conditional compilation and macro contexts, documentation blocks, fences,
            separated or longer comment groups, markup, and malformed declarations. It does not resolve type
            aliases or provide full parity with another language's documentation rules. No correction is offered.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// - Returns: Nothing.\npublic func f() -> Void {}",
            "/// - Returns: A value.\npublic func f() -> Int { 1 }",
            "/// - Returns: Nothing.\nfunc f() {}",
            "/// - Returns: Nothing.\n@MainActor public func f() {}",
            "/// - Returns: `nothing`.\npublic func f() {}",
            "/** - Returns: Nothing. */\npublic func f() {}",
        ]),
        triggeringExamples: #examples([
            "↓/// - Returns: Nothing.\npublic func f() {}",
            "/// Summary.\n↓/// - Returns: Completion.\npublic func f() {}",
        ])
    )
}

private extension DocCImplicitVoidReturnsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, node.modifiers.count == 1,
                  let modifier = node.modifiers.first, modifier.name.tokenKind == .keyword(.public),
                  modifier.detail == nil, node.body != nil, node.signature.returnClause == nil,
                  node.signature.effectSpecifiers == nil, node.genericParameterClause == nil,
                  node.genericWhereClause == nil, !hasExcludedAncestor(node),
                  let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = matchingReturn(in: first.leadingTrivia, startingAt: first.position) else { return }
            violations.append(position)
        }

        private func matchingReturn(in trivia: Trivia, startingAt start: AbsolutePosition) -> AbsolutePosition? {
            var offset = start
            var comments: [(text: String, position: AbsolutePosition)] = []
            var inGroup = false
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment) where !comment.hasPrefix("////"):
                    if inGroup, lineBreaks != 1 {
                        return nil
                    }
                    comments.append((comment, offset))
                    inGroup = true
                    lineBreaks = 0
                case .docBlockComment:
                    return nil
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if inGroup {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    comments = []
                    inGroup = false
                    lineBreaks = 0
                }
            }
            guard inGroup, lineBreaks == 1 else { return nil }
            return matchingField(in: comments)
        }

        private func matchingField(in comments: [(text: String, position: AbsolutePosition)]) -> AbsolutePosition? {
            guard (1...2).contains(comments.count) else { return nil }
            if comments.count == 2, !isSimpleSummary(comments[0].text) {
                return nil
            }
            guard let last = comments.last, isSimpleLine(last.text, prefix: "/// - Returns: ") else { return nil }
            return last.position
        }

        private func isSimpleSummary(_ comment: String) -> Bool {
            guard comment.hasPrefix("/// "), let first = comment.dropFirst(4).utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) else { return false }
            return isSimpleLine(comment, prefix: "/// ")
        }

        private func isSimpleLine(_ comment: String, prefix: String) -> Bool {
            guard comment.hasPrefix(prefix) else { return false }
            let text = comment.dropFirst(prefix.count).utf8
            guard let first = text.first, isASCIIAlphanumeric(first), text.last != 32 else { return false }
            return text.allSatisfy {
                isASCIIAlphanumeric($0) || [32, 33, 39, 44, 45, 46, 58, 59, 63].contains($0)
            }
        }

        private func isASCIIAlphanumeric(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte)
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if let item = current.as(CodeBlockItemSyntax.self),
                   item.parent?.parent?.is(SourceFileSyntax.self) != true {
                    return true
                }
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
