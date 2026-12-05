import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineBeforeReturnRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_before_return",
        name: "Blank Line Before Return",
        description: "Separate a return from the preceding statement with a blank line",
        rationale: """
            This optional style policy reports a `return` directly after another item in the same code block,
            closure, or implicit getter when the items are on consecutive lines. A blank physical line separates
            them. A return that is the only item and a return on the same line as the preceding item are left
            alone. A return directly in a guard's else block is excluded; nested blocks and closures are checked
            independently. The rule does not provide automatic correction.

            To preserve comment association and line-scoped directives, any comment or other non-whitespace
            trivia between the items causes the pair to be skipped. This includes both explanatory comments and
            SwiftLint or formatter commands. Code in conditional-compilation groups, a return directly after a
            compiler directive or macro expansion item, malformed enclosing bodies, and bodies inside macro or
            attribute syntax are excluded. Switch cases without a separate code block are not checked. Macro
            expansion and inactive build conditions are not resolved. A guard directly before a return can also
            be checked by the separate `blank_line_after_guard` rule; projects may choose either policy or both.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func f() -> Int { return 1 }",
            "func f() -> Int { let n = 1; return n }",
            "func f() -> Int {\n    let n = 1\n\n    return n\n}",
            "func f() -> Int {\n    let n = 1 // explanation\n    return n\n}",
            "func f() -> Int {\n    let n = 1\n    // Explain the result.\n    return n\n}",
            "func f() -> Int {\n    let n = 1\n    /* explanation\n\n       continued */\n    return n\n}",
            """
            func f(_ n: Int?) -> Int {
                guard let n else {
                    log()
                    return 0
                }

                return n
            }
            """,
            "func f() -> Int {\n#if DEBUG\n    let n = 1\n    return n\n#endif\n}",
            "func f() -> Int {\n#if DEBUG\n    log()\n#endif\n    return 1\n}",
            "func f() -> Int {\n    #warning(\"review\")\n    return 1\n}",
            "func f() -> Int {\n    let n = 1\n    return n".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func f() -> Int {\n    let n = 1\n    ↓return n\n}",
            "func f() -> Int {\r\n    let n = 1\r\n    ↓return n\r\n}",
            "func f() -> Int {\r    let n = 1\r    ↓return n\r}",
            "let closure = {\n    work()\n    ↓return 1\n}",
            "var value: Int {\n    work()\n    ↓return 1\n}",
            "var value: Int {\n    get {\n        work()\n        ↓return 1\n    }\n}",
            "func f() -> Int {\n    guard ready else { return 0 }\n    ↓return 1\n}",
            "func f() -> Int {\n    let n = 1;\n    ↓return n\n}",
            """
            func f() -> Int {
                guard ready else {
                    if condition {
                        log()
                        ↓return 0
                    }
                    return 0
                }

                return 1
            }
            """,
        ])
    )
}

private extension BlankLineBeforeReturnRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ items: CodeBlockItemListSyntax) {
            guard let owner = items.parent,
                  owner.is(CodeBlockSyntax.self) || owner.is(ClosureExprSyntax.self) ||
                    owner.is(AccessorBlockSyntax.self),
                  !owner.hasError, !hasExcludedAncestor(owner),
                  !(owner.is(CodeBlockSyntax.self) && owner.parent?.is(GuardStmtSyntax.self) == true) else { return }

            for (previous, next) in zip(items, items.dropFirst()) {
                guard !previous.hasError, !next.hasError,
                      !previous.item.is(IfConfigDeclSyntax.self),
                      !previous.item.is(PoundSourceLocationSyntax.self),
                      !previous.item.is(MacroExpansionExprSyntax.self),
                      !previous.item.is(MacroExpansionDeclSyntax.self),
                      let statement = next.item.as(ReturnStmtSyntax.self),
                      newlineCount(in: previous.trailingTrivia + next.leadingTrivia) == 1 else { continue }
                violations.append(statement.returnKeyword.positionAfterSkippingLeadingTrivia)
            }
        }

        private func newlineCount(in trivia: Trivia) -> Int? {
            var count = 0
            for piece in trivia {
                switch piece {
                case let .newlines(value), let .carriageReturns(value), let .carriageReturnLineFeeds(value):
                    count += value
                case .spaces, .tabs:
                    break
                default:
                    return nil
                }
            }
            return count
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor: Syntax? = Syntax(node)
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
