import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OneSidedRangeLineBreakRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "one_sided_range_line_break",
        name: "One-Sided Range Line Break",
        description: "Review a one-sided range followed by a call on the next line",
        rationale: """
            A line break after a postfix `...` can leave a following call as a separate statement. This optional
            advisory checks an unparenthesized `identifier...` initializer of a single identifier binding, with or
            without a type annotation, immediately followed by an unqualified zero-argument call on the next
            physical line. The one-sided expression and the call may be intentional, and custom operators can have
            different meanings. The rule cannot infer intent or types and offers no automatic correction. Comments
            within the declaration, at the call, or between them are excluded. Preceding comments are allowed
            because they lie before the declaration's first token. Blank lines, semicolons, conditional-compilation
            lists, macro or attributed contexts, malformed blocks, and other expressions are outside this narrow check.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let range = start...boundary()",
            "let range = (start...)\nboundary()",
            "let range = start...\n\nboundary()",
            "let range = start... // note\nboundary()",
            "let range = start...\n// note\nboundary()",
            "let /* note */ range = start...\nboundary()",
            "let range /* note */ = start...\nboundary()",
            "let range = /* note */ start...\nboundary()",
            "let range = start...; boundary()",
            "let range = start...\nboundary(1)",
            "let range = start...\nobject.boundary()",
            "let range = start...\nboundary() // note",
            "let range = start...\nboundary { work() }",
            "let range: /* note */ PartialRangeFrom<Int> = start...\nboundary()",
            "let range: PartialRangeFrom<Int> = start...\nboundary(1)",
            "let first = start..., second = other\nboundary()",
            "let range = start...\n#if DEBUG\nboundary()\n#endif",
            "#if DEBUG\nlet range = start...\nboundary()\n#endif",
            "#example { let range = start...\n  boundary() }",
            "@available(*, deprecated) func work() { let range = start...\nboundary() }",
            "@MainActor struct S { func work() { let range = start...\nboundary() } }",
            "let body = { @Sendable in let range = start...\nboundary() }",
            "func work() { let range = start...\nboundary()".asExample(excludeFromDocumentation: true),
            "let body = { let range = start...\nboundary()".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let range = start↓...\nboundary()",
            "var range = start↓...\n  boundary()",
            "let range: PartialRangeFrom<Int> = start↓...\nboundary()",
            "var range: PartialRangeFrom<Int>? = start↓...\nboundary()",
            "let range: (PartialRangeFrom<Int>)? = start↓...\nboundary()",
            "func work() {\n    let range = start↓...\n    boundary()\n}",
            "let body = { let range = start↓...\nboundary() }",
            "let body = {\n    let range: PartialRangeFrom<Int> = start↓...\n    boundary()\n}",
            "let range = `class`↓...\n`continue`()",
            "// note\nlet range = start↓...\nboundary()",
            "let previous = 1 // note\nlet range = start↓...\nboundary()",
            "let emoji = \"😀\"; let range = start↓...\nboundary()".asExample(testWrappingInString: false),
        ])
    )
}

private extension OneSidedRangeLineBreakRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard let parent = node.parent, !parent.hasError,
                  parent.is(SourceFileSyntax.self) || parent.is(CodeBlockSyntax.self) ||
                      parent.is(ClosureExprSyntax.self),
                  !isInsideMacroOrAttribute(node) else { return }
            for (first, second) in zip(node, node.dropFirst()) {
                check(first: first, second: second)
            }
        }

        private func check(first: CodeBlockItemSyntax, second: CodeBlockItemSyntax) {
            guard !first.hasError, !second.hasError, first.semicolon == nil, second.semicolon == nil,
                  let declaration = first.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                  declaration.modifiers.isEmpty, declaration.bindings.count == 1,
                  let binding = declaration.bindings.first, binding.accessorBlock == nil,
                  let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                  case .identifier = pattern.identifier.tokenKind, pattern.identifier.presence == .present,
                  let range = binding.initializer?.value.as(PostfixOperatorExprSyntax.self),
                  range.operator.presence == .present, range.operator.text == "...",
                  isSimpleIdentifier(range.expression),
                  let call = second.item.as(FunctionCallExprSyntax.self), isSimpleIdentifier(call.calledExpression),
                  call.leftParen?.presence == .present, call.rightParen?.presence == .present,
                  call.arguments.isEmpty, call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
                  !hasComments(declaration, includeFirstLeadingTrivia: false), !hasComments(call),
                  isNextPhysicalLine(after: range.operator, before: call)
            else { return }
            violations.append(range.operator.positionAfterSkippingLeadingTrivia)
        }

        private func isSimpleIdentifier(_ expression: ExprSyntax) -> Bool {
            guard let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil,
                  reference.baseName.presence == .present, case .identifier = reference.baseName.tokenKind else {
                return false
            }
            return true
        }

        private func hasComments(_ node: some SyntaxProtocol, includeFirstLeadingTrivia: Bool = true) -> Bool {
            var isFirst = true
            for token in node.tokens(viewMode: .sourceAccurate) {
                if token.trailingTrivia.containsComments {
                    return true
                }
                if includeFirstLeadingTrivia || !isFirst, token.leadingTrivia.containsComments {
                    return true
                }
                isFirst = false
            }
            return false
        }

        private func isNextPhysicalLine(after token: TokenSyntax, before call: FunctionCallExprSyntax) -> Bool {
            let start = token.endPositionBeforeTrailingTrivia.utf8Offset
            let end = call.positionAfterSkippingLeadingTrivia.utf8Offset
            guard start >= 0, start < end, end <= bytes.count else { return false }
            let gap = bytes[start..<end]
            guard gap.allSatisfy({ [9, 10, 13, 32].contains($0) }) else { return false }
            let lineBreak = Array(gap.drop(while: { $0 == 9 || $0 == 32 })
                .reversed().drop(while: { $0 == 9 || $0 == 32 }).reversed())
            return lineBreak == [10] || lineBreak == [13] || lineBreak == [13, 10]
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
