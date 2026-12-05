import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PropertyDocReturnsPrefixRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "property_doc_returns_prefix",
        name: "Property Doc Returns Prefix",
        description: "Review a property documentation line beginning with Returns",
        rationale: """
            This optional English-language style advisory reports a single `/// Returns ` documentation line
            immediately attached to a member property when the remaining text is simple ASCII prose. It checks
            properties with one identifier binding, including stored and computed properties. Local variables,
            module variables, methods, subscripts, and properties inside local types are outside this check.

            Multiple adjacent documentation lines, block comments, blank-line separation, markup, non-ASCII
            summary text, malformed declarations, and properties in attributed, macro, or conditional-compilation
            contexts are skipped. Conditional compilation or macro calls inside a property body are not inspected.
            Findings are located on the documentation line: `disable:next` before that line suppresses the finding,
            while `disable:this` on the following property line does not. The rule does not parse general DocC or
            Markdown, infer inherited documentation, decide what prose is appropriate, or provide an automatic
            correction. Projects may intentionally use
            `Returns` in property documentation and can disable this optional policy. `missing_docs` checks for
            documentation presence; `orphaned_doc_comment` checks attachment rather than prose style.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "struct Box {\n/// The current value.\nvar value: Int { 1 }\n}",
            "struct Box {\n/// Returns value.\n/// More details.\nvar value: Int { 1 }\n}",
            "struct Box {\n/// Returns value.\n\nvar value: Int { 1 }\n}",
            "struct Box {\n// Returns value.\nvar value: Int { 1 }\n}",
            "struct Box {\n/** Returns value. */\nvar value: Int { 1 }\n}",
            "struct Box {\n/// Returns `value`.\nvar value: Int { 1 }\n}",
            "struct Box {\n/// Returns value.\nfunc value() -> Int { 1 }\n}",
            "/// Returns value.\nvar value: Int { 1 }",
            "@MainActor struct Box {\n/// Returns value.\nvar value: Int { 1 }\n}",
        ]),
        triggeringExamples: #examples([
            "struct Box {\n↓/// Returns the value.\nvar value: Int { 1 }\n}",
            "struct Box {\n↓/// Returns the count.\nprivate let count: Int = 1\n}",
        ])
    )
}

private extension PropertyDocReturnsPrefixRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: VariableDeclSyntax) {
            guard !node.hasError, node.attributes.isEmpty, node.parent?.is(MemberBlockItemSyntax.self) == true,
                  let binding = node.bindings.onlyElement, binding.pattern.is(IdentifierPatternSyntax.self),
                  !hasExcludedAncestor(node), let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = matchingComment(in: first.leadingTrivia, startingAt: first.position) else { return }
            violations.append(position)
        }

        private func matchingComment(in trivia: Trivia, startingAt start: AbsolutePosition) -> AbsolutePosition? {
            var offset = start
            var candidate: AbsolutePosition?
            var docCount = 0
            var hasDocBlock = false
            var inGroup = false
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment) where !comment.hasPrefix("////"):
                    if !inGroup || lineBreaks > 1 {
                        candidate = nil
                        docCount = 0
                        hasDocBlock = false
                    }
                    inGroup = true
                    docCount += 1
                    if docCount == 1, isSelectedComment(comment) {
                        candidate = offset
                    }
                    lineBreaks = 0
                case .docBlockComment:
                    if !inGroup || lineBreaks > 1 {
                        candidate = nil
                        docCount = 0
                    }
                    inGroup = true
                    hasDocBlock = true
                    lineBreaks = 0
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if inGroup {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    candidate = nil
                    docCount = 0
                    hasDocBlock = false
                    inGroup = false
                    lineBreaks = 0
                }
            }
            return inGroup && !hasDocBlock && docCount == 1 && lineBreaks == 1 ? candidate : nil
        }

        private func isSelectedComment(_ comment: String) -> Bool {
            let prefix = "/// Returns "
            guard comment.hasPrefix(prefix) else { return false }
            let text = comment.dropFirst(prefix.count).utf8
            guard let first = text.first, isASCIIAlphanumeric(first) else { return false }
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
