import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineAfterGuardRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_after_guard",
        name: "Blank Line After Guard",
        description: "Separate a guard clause from the following statement with a blank line",
        rationale: """
            This optional style separates a guard from the next item in the same statement list. Consecutive
            guards may form a group, and a guard at the end of a block requires no blank line. Conditional
            compilation branches are checked independently; a following conditional block is treated as an
            item, and a guard at the end of any branch is checked against the item after the conditional block.
            A blank line after that guard within its branch also separates it from the following item. Conditions
            are not evaluated. A blank line inside a comment does not count. Before a declaration, non-banner
            documentation comments are conservatively treated as belonging to it, even when separated by a blank
            line. Before an expression or compiler directive, they are treated as ordinary comments. Comments
            beginning with `////` or `/***` are treated as banners. Incomplete syntax is skipped. No automatic
            correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func work() {\n    guard ready else { return }\n\n    action()\n}",
            "func work() {\r\n    guard ready else { return }\r\n\r\n    action()\r\n}",
            "func work() {\r    guard ready else { return }\r\r    action()\r}",
            "func work() {\n    guard ready else { return }\n}",
            "func work() {\n    guard a else { return }\n    guard b else { return }\n\n    action()\n}",
            "func work() {\n    guard a else { return }; guard b else { return }\n}",
            "func work() {\n    guard ready else { return } // reason\n\n    action()\n}",
            "func work() {\n    guard ready else { return }\n    //// Banner\n\n    action()\n}",
            "func work() {\n    guard ready else { return }\n    /*** Banner */\n\n    action()\n}",
            "func work() {\n    guard ready else { return }\n    /// A note.\n\n    action()\n}",
            "func work() {\n    guard ready else { return }\n    /** A note. */\n\n    action()\n}",
            "func work() {\n    guard ready else { return }\n    //// Banner\n\n    func action() {}\n}",
            """
            func work() {
                guard ready else { return }

                /// Explains the next declaration.
                func action() {}
            }
            """,
            "func work() {\n    guard ready else { return }\n    /* comment\n\n       continued */\n\n    action()\n}",
            "func work() {\n    #if DEBUG\n    guard ready else { return }\n    #endif\n\n    action()\n}",
            "func work() {\n    #if DEBUG\n    guard ready else { return }\n\n    #endif\n    action()\n}",
            """
            func work() {
                #if DEBUG
                guard a else { return }

                #else
                guard b else { return }

                #endif
                action()
            }
            """,
            """
            func work() {
                #if A
                #if B
                guard ready else { return }

                #endif
                #endif
                action()
            }
            """,
            """
            func work() {
                #if A
                #if B
                guard ready else { return }
                #endif

                #endif
                action()
            }
            """,
            """
            func work() {
                #if DEBUG
                guard ready else { return }

                #else
                #endif
                action()
            }
            """,
            """
            func work() {
                #if A
                guard first else { return }

                action()
                #elseif B
                guard second else { return }

                #elseif C
                other()
                #else
                #endif
                action()
            }
            """,
            """
            func work() {
                #if DEBUG
                guard first else { return }
                #endif
                guard second else { return }
            }
            """,
            """
            func work() {
                #if DEBUG
                guard ready else { return }

                /// Note at the end of the branch.
                #endif
                action()
            }
            """,
            """
            func work() {
                #if DEBUG
                guard ready else { return }
                /// Note at the end of the branch.

                #endif
                action()
            }
            """,
            "func work() {\n    guard ready else { return }\n\n    #if DEBUG\n    action()\n    #endif\n}",
            "func work() { guard ready else { return }\n    broken(".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func work() {\n    guard ready else { return }\n    ↓action()\n}",
            "func work() { guard ready else { return }; ↓action() }",
            "func work() {\n    guard a else { return }\n    guard b else { return }\n    ↓action()\n}",
            "func work() {\r\n    guard ready else { return }\r\n    ↓action()\r\n}",
            "func work() {\n    guard ready else { return } // reason\n    ↓action()\n}",
            "func work() {\n    guard ready else { return }\n    /// Explains action.\n    ↓func action() {}\n}",
            "func work() {\n    guard ready else { return }\n    /// Explains action.\n\n    ↓func action() {}\n}",
            "func work() {\n    guard ready else { return }\n    /** Explains action. */\n\n    ↓func action() {}\n}",
            "func work() {\n    guard ready else { return }\n    //// Banner\n    ↓action()\n}",
            "func work() {\n    guard ready else { return }\n    /// A note.\n    ↓action()\n}",
            "func work() {\n    guard ready else { return }\n    /* comment\n\n       continued */\n    ↓action()\n}",
            "func work() {\n    #if DEBUG\n    guard ready else { return }\n    #endif\n    ↓action()\n}",
            """
            func work() {
                #if DEBUG
                guard a else { return }

                #else
                guard b else { return }
                #endif
                ↓action()
            }
            """,
            """
            func work() {
                #if A
                #if B
                guard ready else { return }
                #endif
                #endif
                ↓action()
            }
            """,
            """
            func work() {
                #if DEBUG
                guard ready else { return }
                /* comment

                   continued */
                #endif
                ↓action()
            }
            """,
            """
            func work() {
                #if DEBUG
                guard ready else { return }
                #else

                #endif
                ↓action()
            }
            """,
            """
            func work() {
                #if A
                guard first else { return }

                #elseif B
                guard second else { return }
                #elseif C
                other()
                #else
                #endif
                ↓action()
            }
            """,
            """
            func work() {
                #if DEBUG
                guard ready else { return }
                /// Note at the end of the branch.
                #endif
                ↓action()
            }
            """,
            "func work() {\n    guard ready else { return }\n    ↓#if DEBUG\n    action()\n    #endif\n}",
            "let emoji = \"😀\"\nfunc work() {\n    guard ready else { return }\n    ↓action()\n}",
        ])
    )
}

private extension BlankLineAfterGuardRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ items: CodeBlockItemListSyntax) {
            guard !hasIncompleteEnclosingBody(items) else { return }
            for (previous, next) in zip(items, items.dropFirst()) {
                let stopAtDocComment = next.item.as(DeclSyntax.self) != nil &&
                    !next.item.is(IfConfigDeclSyntax.self) && !next.item.is(PoundSourceLocationSyntax.self)
                guard !previous.hasError, !next.hasError,
                      !next.item.is(GuardStmtSyntax.self),
                      endsWithUnseparatedGuard(previous.item),
                      !hasBlankLine(previous.trailingTrivia + next.leadingTrivia, stopAtDocComment: stopAtDocComment),
                      let token = next.firstToken(viewMode: .sourceAccurate), token.presence == .present else {
                    continue
                }
                violations.append(token.positionAfterSkippingLeadingTrivia)
            }
        }

        private func hasIncompleteEnclosingBody(_ items: CodeBlockItemListSyntax) -> Bool {
            var ancestor = items.parent
            while let node = ancestor {
                if node.is(IfConfigDeclSyntax.self), node.hasError {
                    return true
                }
                if node.is(CodeBlockSyntax.self) || node.is(ClosureExprSyntax.self) ||
                    node.is(AccessorBlockSyntax.self) || node.is(SwitchExprSyntax.self) {
                    return node.hasError
                }
                if node.is(SourceFileSyntax.self) {
                    return false
                }
                ancestor = node.parent
            }
            return false
        }

        private func endsWithUnseparatedGuard(_ item: CodeBlockItemSyntax.Item) -> Bool {
            if item.is(GuardStmtSyntax.self) {
                return true
            }
            guard let conditional = item.as(IfConfigDeclSyntax.self) else { return false }
            let clauses = Array(conditional.clauses)
            return clauses.enumerated().contains { index, clause in
                guard let statements = clause.elements?.as(CodeBlockItemListSyntax.self),
                      let last = statements.last, !last.hasError else { return false }
                let boundary = index + 1 < clauses.count ? clauses[index + 1].poundKeyword : conditional.poundEndif
                return !hasBlankLine(last.trailingTrivia + boundary.leadingTrivia, stopAtDocComment: false) &&
                    endsWithUnseparatedGuard(last.item)
            }
        }

        private func hasBlankLine(_ trivia: Trivia, stopAtDocComment: Bool = true) -> Bool {
            var consecutiveNewlines = 0
            var found = false
            for piece in trivia {
                switch piece {
                case let .newlines(count), let .carriageReturns(count), let .carriageReturnLineFeeds(count):
                    consecutiveNewlines += count
                    found = found || consecutiveNewlines >= 2
                case .spaces, .tabs:
                    break
                case let .docLineComment(comment), let .docBlockComment(comment):
                    let isBanner = comment.hasPrefix("////") || comment.hasPrefix("/***")
                    if stopAtDocComment, !isBanner {
                        return found
                    }
                    consecutiveNewlines = 0
                default:
                    consecutiveNewlines = 0
                }
            }
            return found
        }
    }
}
