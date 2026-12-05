import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineAfterConditionalImportsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_after_conditional_imports",
        name: "Blank Line After Conditional Imports",
        description: "Review a missing blank line after a simple leading conditional import block",
        rationale: """
            This optional project style checks a single leading top-level `#if` block followed immediately by a
            top-level type, extension, or function declaration. Every conditional branch must contain only direct,
            unadorned imports or be empty, and at least one import must be written. A missing blank line after
            `#endif` is reported when the gap contains only ASCII spaces, tabs, and line breaks. CR, LF and CRLF
            are treated as physical line breaks. Comments before the block are allowed; comments in the block or
            between it and the declaration cause a skip.

            A preceding declaration or import, additional import groups, nested conditionals, attributed declarations
            or imports, macro-generated imports, source-location directives, syntax errors, other whitespace and end
            of file are outside this narrow check. Build conditions are not evaluated. This is a project-specific
            layout preference, not a general Swift directive prolog. `imports_at_top` addresses order,
            `sorted_imports` addresses sorting, and `vertical_whitespace` limits excess empty lines. Coordinate with
            formatter settings. This
            advisory does not move or change code and has no automatic correction.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "#if canImport(Foundation)\nimport Foundation\n#endif\n\nstruct S {}",
            "#if FIRST\nimport First\n#endif\nimport Second\nstruct S {}",
            "import First\n#if SECOND\nimport Second\n#endif\nstruct S {}",
            "#if FIRST\nimport First\n#endif\n// explanation\nstruct S {}",
            "#if FIRST\nimport First\n#endif\n@MainActor struct S {}",
            "#if FIRST\nimport First\n#endif",
        ]),
        triggeringExamples: #examples([
            "#if canImport(Foundation)\nimport Foundation\n#endif\n↓struct S {}",
            "#if FIRST\nimport First\n#else\nimport Second\n#endif\n↓func f() {}",
        ])
    )
}

private extension BlankLineAfterConditionalImportsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            let items = Array(node.statements.prefix(2))
            guard !node.hasError, items.count == 2,
                  let conditional = items[0].item.as(IfConfigDeclSyntax.self),
                  conditional.poundEndif.presence == .present,
                  isSimpleImportBlock(conditional), !hasInternalComment(conditional),
                  isSupportedDeclaration(Syntax(items[1].item)), !containsSourceLocation(Syntax(node)) else {
                return .skipChildren
            }
            let start = conditional.poundEndif.endPositionBeforeTrailingTrivia.utf8Offset
            let target = items[1].positionAfterSkippingLeadingTrivia
            let end = target.utf8Offset
            let bytes = Array(file.contents.utf8)
            guard start >= 0, start < end, end <= bytes.count,
                  let lineBreaks = physicalLineBreaks(bytes[start..<end]), lineBreaks == 1 else {
                return .skipChildren
            }
            violations.append(target)
            return .skipChildren
        }

        private func isSimpleImportBlock(_ conditional: IfConfigDeclSyntax) -> Bool {
            var sawImport = false
            for clause in conditional.clauses {
                guard let elements = clause.elements else { continue }
                guard let items = elements.as(CodeBlockItemListSyntax.self) else { return false }
                for item in items {
                    guard let declaration = item.item.as(ImportDeclSyntax.self), !declaration.hasError,
                          declaration.attributes.isEmpty, declaration.modifiers.isEmpty else { return false }
                    sawImport = true
                }
            }
            return sawImport
        }

        private func isSupportedDeclaration(_ node: Syntax) -> Bool {
            guard !node.hasError else { return false }
            if let attributed = node.asProtocol((any WithAttributesSyntax).self), !attributed.attributes.isEmpty {
                return false
            }
            return node.is(StructDeclSyntax.self) || node.is(ClassDeclSyntax.self) ||
                node.is(EnumDeclSyntax.self) || node.is(ActorDeclSyntax.self) || node.is(ProtocolDeclSyntax.self) ||
                node.is(ExtensionDeclSyntax.self) || node.is(FunctionDeclSyntax.self)
        }

        private func hasInternalComment(_ node: IfConfigDeclSyntax) -> Bool {
            let start = node.positionAfterSkippingLeadingTrivia
            let end = node.endPositionBeforeTrailingTrivia
            for token in node.tokens(viewMode: .sourceAccurate) {
                var position = token.position
                for piece in token.leadingTrivia {
                    if piece.isComment, position >= start, position < end {
                        return true
                    }
                    position += piece.sourceLength
                }
                position = token.endPositionBeforeTrailingTrivia
                for piece in token.trailingTrivia {
                    if piece.isComment, position >= start, position < end {
                        return true
                    }
                    position += piece.sourceLength
                }
            }
            return false
        }

        private func containsSourceLocation(_ node: Syntax) -> Bool {
            if node.is(PoundSourceLocationSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsSourceLocation($0) }
        }

        private func physicalLineBreaks(_ bytes: ArraySlice<UInt8>) -> Int? {
            var count = 0
            var index = bytes.startIndex
            while index < bytes.endIndex {
                switch bytes[index] {
                case 32, 9:
                    index += 1
                case 10:
                    count += 1
                    index += 1
                case 13:
                    count += 1
                    index += 1
                    if index < bytes.endIndex, bytes[index] == 10 {
                        index += 1
                    }
                default:
                    return nil
                }
            }
            return count
        }
    }
}
