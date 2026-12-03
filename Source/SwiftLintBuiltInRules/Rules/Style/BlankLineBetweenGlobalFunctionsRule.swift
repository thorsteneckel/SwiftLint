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
            This optional style advisory checks two immediately adjacent function declarations in a source file's
            top-level item list. If the second begins on the next physical line, it reports the second `func`.
            Same-line declarations and pairs already separated by a blank line are outside this check. Local
            functions, methods, other declaration kinds, and conditional-compilation branch item lists are not
            checked. A separate `#if` elsewhere in the file does not disable an otherwise eligible pair.

            Both declarations and their intervening trivia must be free of comments, attributes, macros,
            conditional compilation, source-location directives and syntax errors. Other trivia in the gap is
            conservatively skipped. This can exclude valid code, including documented or attributed APIs. A file's
            generated status is not resolved automatically; use project exclusions where needed. No automatic
            correction is offered. `blank_line_between_methods` addresses type and extension member methods,
            whereas `vertical_whitespace` limits excessive blank lines.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func first() {}\n\nfunc second() {}",
            "func first() {}; func second() {}",
            "func outer() { func first() {}\nfunc second() {} }",
            "struct S { func first() {}\nfunc second() {} }",
            "func first() {}\n// Explanation.\nfunc second() {}",
            "func first() {}\n@available(*, deprecated) func second() {}",
            "func first() {}\n#if DEBUG\nfunc second() {}\n#endif",
            "func first() { #example() }\nfunc second() {}",
        ]),
        triggeringExamples: #examples([
            "let sentinel = 0\nfunc first() {}\n↓func second() {}",
            "let sentinel = 0\r\nfunc first() {}\r\n↓func second() {}".asExample(testWrappingInString: false),
            "let sentinel = 0\rfunc first() {}\r↓func second() {}".asExample(testWrappingInString: false),
        ])
    )
}

private extension BlankLineBetweenGlobalFunctionsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SourceFileSyntax) {
            for (previous, next) in zip(node.statements, node.statements.dropFirst()) {
                guard let first = previous.item.as(FunctionDeclSyntax.self),
                      let second = next.item.as(FunctionDeclSyntax.self),
                      !previous.hasError, !next.hasError,
                      first.attributes.isEmpty, second.attributes.isEmpty,
                      second.funcKeyword.presence == .present,
                      hasOneNewline(previous.trailingTrivia + next.leadingTrivia),
                      !containsComment(previous), !containsComment(next),
                      !containsExcludedSyntax(Syntax(previous)), !containsExcludedSyntax(Syntax(next)) else {
                    continue
                }
                violations.append(second.funcKeyword.positionAfterSkippingLeadingTrivia)
            }
        }

        private func hasOneNewline(_ trivia: Trivia) -> Bool {
            var count = 0
            for piece in trivia {
                switch piece {
                case .spaces, .tabs:
                    break
                case let .newlines(value), let .carriageReturns(value), let .carriageReturnLineFeeds(value):
                    count += value
                default:
                    return false
                }
            }
            return count == 1
        }

        private func containsComment(_ node: some SyntaxProtocol) -> Bool {
            node.tokens(viewMode: .sourceAccurate).contains { token in
                token.leadingTrivia.containsComments || token.trailingTrivia.containsComments
            }
        }

        private func containsExcludedSyntax(_ node: Syntax) -> Bool {
            if node.is(IfConfigDeclSyntax.self) || node.is(PoundSourceLocationSyntax.self) ||
                node.is(MacroExpansionExprSyntax.self) || node.is(MacroExpansionDeclSyntax.self) ||
                node.is(AttributeSyntax.self) {
                return true
            }
            return node.children(viewMode: .sourceAccurate).contains { containsExcludedSyntax($0) }
        }
    }
}
