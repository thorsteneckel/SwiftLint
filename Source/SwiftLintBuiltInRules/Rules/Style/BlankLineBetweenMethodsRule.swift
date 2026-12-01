import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BlankLineBetweenMethodsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "blank_line_between_methods",
        name: "Blank Line Between Methods",
        description: "Separate adjacent methods with a blank line",
        rationale: """
            This rule checks adjacent function declarations in the same type or extension member list. Each
            conditional compilation branch has its own member list; declarations on opposite sides of a conditional
            are not compared. Initializers, subscripts, properties, and local or global functions are not checked.
            A blank line inside a comment does not count. If documentation comments precede the next method,
            the separating blank line must occur before those comments. No automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "struct S {\n    func first() {}\n\n    func second() {}\n}",
            "struct S {\r\n    func first() {}\r\n\r\n    func second() {}\r\n}",
            "struct S {\r    func first() {}\r\r    func second() {}\r}",
            """
            struct S {
                func first() {}

                /** Doc

                 * continued */
                @available(*, deprecated)
                func second() {}
            }
            """,
            "struct S {\n    func first() {}\n    \t\n    func second() {}\n}",
            """
            struct S {
                func first() {}

                /// Documentation.
                @available(*, deprecated)
                func second() {}
            }
            """,
            "struct S {\n    func first() {} // first\n\n    // second\n    func second() {}\n}",
            "struct S {\n    func first() {}\n    /* comment\n\n       continued */\n\n    func second() {}\n}",
            "struct S { func first() {}; var value = 0; func second() {} }",
            "struct S { func first() {}; init() {}; func second() {} }",
            "func first() {}\nfunc second() {}",
            "struct S { func outer() { func first() {}; func second() {} } }",
            "struct S {\n    func first() {}\n    #if FLAG\n    func second() {}\n    #endif\n    func third() {}\n}",
            """
            struct S {
                #if FLAG
                func first() {}

                func second() {}
                #else
                func third() {}

                func fourth() {}
                #endif
            }
            """,
            "struct S {\n    func first(\n    func second() {}\n}".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "struct S {\n    func first() {}\n    ↓func second() {}\n}",
            "struct S {\r\n    func first() {}\r\n    ↓func second() {}\r\n}",
            "struct S {\r    func first() {}\r    ↓func second() {}\r}",
            """
            struct S {
                func first() {}
                /** Doc

                 * continued */
                ↓@available(*, deprecated)
                func second() {}
            }
            """,
            """
            struct S {
                #if FLAG
                func first() {}
                ↓func second() {}
                #if OTHER
                func third() {}
                ↓func fourth() {}
                #else
                func fifth() {}
                ↓func sixth() {}
                #endif
                func seventh() {}
                #endif
            }
            """,
            "struct S { func first() {}; ↓func second() {} }",
            "struct S {\n    func first() {}\n    /// Documentation.\n    ↓func second() {}\n}",
            "struct S {\n    func first() {}\n    /// Documentation.\n\n    ↓func second() {}\n}",
            "struct S {\n    func first() {}\n    ↓@available(*, deprecated)\n    func second() {}\n}",
            "struct S {\n    func first() {} // first\n    // second\n    ↓func second() {}\n}",
            "struct S {\n    func first() {}\n    /* comment\n\n       continued */\n    ↓func second() {}\n}",
            """
            struct S {
                #if FLAG
                func first() {}
                ↓func second() {}
                #else
                func third() {}
                ↓func fourth() {}
                #endif
            }
            """,
            "protocol P {\n    func first()\n    ↓func second()\n}",
            "extension S {\n    static func first() {}\n    ↓class func second() {}\n}",
        ])
    )
}

private extension BlankLineBetweenMethodsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ members: MemberBlockItemListSyntax) {
            for (previous, next) in zip(members, members.dropFirst()) {
                guard previous.decl.is(FunctionDeclSyntax.self), next.decl.is(FunctionDeclSyntax.self),
                      !previous.hasError, !next.hasError,
                      !hasSeparatingBlankLine(previous.trailingTrivia + next.leadingTrivia) else {
                    continue
                }
                violations.append(next.decl.positionAfterSkippingLeadingTrivia)
            }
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
                    // The blank line must precede the documentation block for the next method.
                    return foundBlankLine
                default:
                    // Comment text, including newlines inside a block comment, is not a blank line.
                    consecutiveNewlines = 0
                }
            }
            return foundBlankLine
        }
    }
}
