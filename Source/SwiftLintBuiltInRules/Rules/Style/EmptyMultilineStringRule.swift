import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct EmptyMultilineStringRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_multiline_string",
        name: "Empty Multiline String",
        description: "Review empty multiline string literals",
        rationale: """
            A multiline string with no text may be less clear than an ordinary empty string. This optional rule
            checks ordinary multiline string literals whose text segments are all empty after indentation and line
            continuations are removed. A retained space, newline, character escape or interpolation is preserved.
            Extended delimiters, literals within macros or attributes, and literals inside attributed enclosing
            declarations or closure signatures are skipped. The rule does not infer a target type or offer an
            automatic correction; source spelling or a custom literal type may matter.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let text = \"\"\"\n \\\n\n\"\"\"",
            "let text = \"\"\"\n\\\n\n\n\"\"\"",
            "let text = \"\"\"\n\\(\"\")\n\"\"\"",
            "let text = \"\"",
            "let text = \"\"\"\nhello\n\"\"\"",
            "let text = \"\"\"\n\n\n\"\"\"",
            "let text = \"\"\"\n  \n\"\"\"",
            "let text = #\"\"\"\n\"\"\"#",
            "let text = #example(\"\"\"\n\"\"\")",
            "@Example(value: \"\"\"\n\"\"\") struct S {}",
            "@Example var text = \"\"\"\n\"\"\"",
            "let closure = { @Sendable in \"\"\"\n\"\"\" }",
            "// \"\"\"\n// \"\"\"",
            "let text = \"\"\"\n\"\"".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let text = ↓\"\"\"\n\\\n\n\"\"\"".asExample(testWrappingInString: false),
            "let text = ↓\"\"\"\n\"\"\"".asExample(testWrappingInString: false),
            "let text = ↓\"\"\"\n    \"\"\"".asExample(testWrappingInString: false),
            "let text = ↓\"\"\"\n    \n    \"\"\"".asExample(testWrappingInString: false),
            "let emoji = \"😀\"; let text = ↓\"\"\"\n\"\"\""
                .asExample(testWrappingInString: false),
        ])
    )
}

private extension EmptyMultilineStringRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: StringLiteralExprSyntax) {
            guard !node.hasError, node.openingPounds == nil, node.closingPounds == nil,
                  node.openingQuote.presence == .present, node.closingQuote.presence == .present,
                  node.openingQuote.tokenKind == .multilineStringQuote,
                  node.closingQuote.tokenKind == .multilineStringQuote,
                  isEmpty(node), !isInsideMacroOrAttribute(node) else { return }
            violations.append(node.openingQuote.positionAfterSkippingLeadingTrivia)
        }

        private func isEmpty(_ node: StringLiteralExprSyntax) -> Bool {
            node.segments.allSatisfy { element in
                guard let segment = element.as(StringSegmentSyntax.self), segment.content.presence == .present
                else { return false }
                return segment.content.text.isEmpty
            }
        }

        private func isInsideMacroOrAttribute(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
