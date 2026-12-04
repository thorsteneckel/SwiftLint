import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCUnmatchedSingleParameterRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_unmatched_single_parameter",
        name: "DocC Unmatched Single Parameter",
        description: "Review a simple documented parameter name not present in the function",
        rationale: """
            This optional advisory checks one directly attached `/// - Parameter name: description` line on a
            nonlocal function with exactly one unambiguous parameter. It reports when the documented ASCII name
            differs from the parameter's single written ASCII name. It requires a simple named type and skips
            second parameter names, wildcard names, parameter attributes or modifiers, defaults, variadics,
            trailing commas, generic functions, and comments in the parameter clause. The finding is on the
            documentation line, so line-scoped disable commands must cover that line.

            Multiple or separated documentation lines, block documentation, markup, non-ASCII text, attributes,
            enclosing conditional compilation or macro contexts, local functions, and malformed nodes are outside
            this check. Conditional compilation or macros inside the function body are not inspected. The rule
            does not require missing tags, parse general DocC, inspect inherited or external documentation, or
            claim full parity with another language's documentation rules. Separately enabled swift-format
            `ValidateDocumentationComments` also checks documented parameter names and may overlap this advisory.
            No automatic correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "/// - Parameter value: A number.\nfunc work(value: Int) {}",
            "/// Summary.\nfunc work(value: Int) {}",
            "/// - Parameter other: A number.\nfunc work(_ value: Int) {}",
            "/// - Parameter other: A number.\nfunc work(label value: Int) {}",
            "/// - Parameter other: A number.\nfunc work(value: Int, count: Int) {}",
            "/// Summary.\n/// - Parameter other: A number.\nfunc work(value: Int) {}",
            "/// - Parameter other: `value`.\nfunc work(value: Int) {}",
            "/// - Parameter other: A number.\n@MainActor func work(value: Int) {}",
        ]),
        triggeringExamples: #examples([
            "↓/// - Parameter other: A number.\nfunc work(value: Int) {}",
            "struct Box {\n↓/// - Parameter missing: A count.\nfunc update(count: Int) {}\n}",
        ])
    )
}

private extension DocCUnmatchedSingleParameterRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            let clause = node.signature.parameterClause
            guard !node.hasError, node.attributes.isEmpty, node.name.presence == .present,
                  case .identifier = node.name.tokenKind, node.genericParameterClause == nil,
                  node.genericWhereClause == nil, clause.leftParen.presence == .present,
                  clause.rightParen.presence == .present, let parameter = clause.parameters.onlyElement,
                  parameter.attributes.isEmpty, parameter.modifiers.isEmpty, parameter.secondName == nil,
                  parameter.firstName.presence == .present, case .identifier = parameter.firstName.tokenKind,
                  isSimpleIdentifier(parameter.firstName.text[...]), parameter.colon.presence == .present,
                  parameter.ellipsis == nil, parameter.defaultValue == nil, parameter.trailingComma == nil,
                  let type = parameter.type.as(IdentifierTypeSyntax.self), type.genericArgumentClause == nil,
                  !hasParameterComment(clause), !hasExcludedAncestor(node),
                  let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = unmatchedComment(in: first.leadingTrivia, startingAt: first.position,
                                                  parameterName: parameter.firstName.text) else { return }
            violations.append(position)
        }

        private func hasParameterComment(_ clause: FunctionParameterClauseSyntax) -> Bool {
            clause.leftParen.trailingTrivia.containsComments || clause.rightParen.leadingTrivia.containsComments ||
                clause.parameters.tokens(viewMode: .sourceAccurate).contains {
                    $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                }
        }

        private func unmatchedComment(
            in trivia: Trivia,
            startingAt start: AbsolutePosition,
            parameterName: String
        ) -> AbsolutePosition? {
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
                    if docCount == 1, let name = documentedName(comment), name != parameterName {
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

        private func documentedName(_ comment: String) -> String? {
            let prefix = "/// - Parameter "
            guard comment.hasPrefix(prefix) else { return nil }
            let field = comment.dropFirst(prefix.count)
            guard let separator = field.firstIndex(of: ":") else { return nil }
            let name = field[..<separator]
            let suffix = field[field.index(after: separator)...]
            guard isSimpleIdentifier(name), suffix.first == " ", isSimpleText(suffix.dropFirst()) else { return nil }
            return String(name)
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
