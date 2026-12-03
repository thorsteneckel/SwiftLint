import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineBetweenGlobalFunctionsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_between_global_functions",
        name: "Blank Line Between Global Functions",
        description: "Separate adjacent global function declarations with a blank line",
        rationale: """
            This optional style advisory checks adjacent function declarations in a source file's top-level item
            list or in the same top-level conditional-compilation branch. It reports the second `func` when there
            is no blank line between declarations, including declarations on one line. Branches are checked
            independently, and functions across a conditional-compilation boundary are not compared. Local functions,
            methods, types and mixed declaration pairs are not checked.

            Documentation comments and attributes remain part of the second declaration group: a separating blank
            line must precede its documentation. Newlines inside comments do not count as blank lines. Comments,
            macros and conditional compilation inside function bodies do not affect the gap. A file's generated
            status is not resolved automatically; use project exclusions where needed. Syntax errors in either
            declaration cause the pair to be skipped. No automatic correction is offered. `vertical_whitespace`
            limits excessive blank lines.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func first() {}\n\nfunc second() {}",
            "func outer() { func first() {}\nfunc second() {} }",
            "struct S { func first() {}\nfunc second() {} }",
            "func first() {}\n\n/// Explanation.\n@available(*, deprecated) func second() {}",
            "func first() {}\n#if DEBUG\nfunc second() {}\n#endif",
        ]),
        triggeringExamples: #examples([
            "let sentinel = 0\nfunc first() {}\n↓func second() {}",
            "func first() {}; ↓func second() {}",
            "func first() { /* body */ }\n/// Documentation.\n@MainActor\n↓func second() {}",
            "#if DEBUG\nfunc first() {}\n↓func second() {}\n#endif",
            "let sentinel = 0\r\nfunc first() {}\r\n↓func second() {}".asExample(testWrappingInString: false),
            "let sentinel = 0\rfunc first() {}\r↓func second() {}".asExample(testWrappingInString: false),
        ])
    )
}

private extension BlankLineBetweenGlobalFunctionsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SourceFileSyntax) {
            check(node.statements)
        }

        override func visitPost(_ node: IfConfigClauseSyntax) {
            guard isAtGlobalScope(node),
                  let statements = node.elements?.as(CodeBlockItemListSyntax.self) else { return }
            check(statements)
        }

        private func check(_ items: CodeBlockItemListSyntax) {
            for (previous, next) in zip(items, items.dropFirst()) {
                guard previous.item.is(FunctionDeclSyntax.self),
                      let second = next.item.as(FunctionDeclSyntax.self),
                      !previous.hasError, !next.hasError, second.funcKeyword.presence == .present,
                      !hasSeparatingBlankLine(previous.trailingTrivia + next.leadingTrivia) else { continue }
                violations.append(second.funcKeyword.positionAfterSkippingLeadingTrivia)
            }
        }

        private func isAtGlobalScope(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(SourceFileSyntax.self) {
                    return true
                }
                if current.is(CodeBlockSyntax.self) || current.is(ClosureExprSyntax.self) ||
                    current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) || current.asProtocol((any DeclGroupSyntax).self) != nil {
                    return false
                }
                ancestor = current.parent
            }
            return false
        }

        private func hasSeparatingBlankLine(_ trivia: Trivia) -> Bool {
            var consecutiveNewlines = 0
            var foundBlankLine = false
            for piece in trivia {
                switch piece {
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    consecutiveNewlines += count
                    foundBlankLine = foundBlankLine || consecutiveNewlines >= 2
                case .spaces, .tabs:
                    break
                case .docLineComment, .docBlockComment:
                    return foundBlankLine
                default:
                    consecutiveNewlines = 0
                }
            }
            return foundBlankLine
        }
    }
}
