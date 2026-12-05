import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct FirstConditionOnKeywordLineRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "first_condition_on_keyword_line",
        name: "First Condition on Keyword Line",
        description: "Review a first condition placed on a line after its control-flow keyword",
        rationale: """
            A project may prefer to keep the first condition on the same line as its `if`, `guard`, or `while`
            keyword. This optional advisory checks the first token of expressions, bindings, and condition lists
            when the intervening text contains a line feed or carriage return and consists solely of ASCII spaces,
            tabs, line feeds, and carriage returns. Comments or other whitespace in that gap, malformed syntax,
            `repeat`-`while`, and macro or attributed contexts are skipped. The rule does not automatically
            correct code. Long conditions may need another layout, and multiline `guard` conditions may conflict
            with swift-format. Enable this rule only with a compatible formatter profile.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "if ready {}",
            "guard ready else { return }",
            "while ready { break }",
            "if /* explanation */\n    ready {}",
            "if // explanation\n    ready {}",
            "if\n    // explanation\n    ready {}",
            "if\n    #predicate() {}",
            "if\n    ready, #predicate() {}",
            "let value = #example({ if\n    ready {} })",
            "@available(*, deprecated) func f() { if\n    ready {} }",
            "let body = { @Sendable in if\n    ready {} }",
            "if\u{000C}\n    ready {}",
            "if\u{000B}\n    ready {}",
            "if\n\u{00A0}ready {}",
            "repeat {} while\n    ready",
            "if\n    ready {".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "if\n    ↓ready {}",
            "guard\n    ↓ready else { return }",
            "while\n    ↓ready { break }",
            "if\r    ↓ready {}".asExample(testWrappingInString: false),
            "if\r\n    ↓ready {}".asExample(testWrappingInString: false),
            "if first {} else if\n    ↓second {}",
            "#if DEBUG\nif\n    ↓ready {}\n#endif",
            "if\n    ↓`switch` {}",
            "if\n    ↓ready, another {}",
            "if\n    ↓let value = optional {}",
            "if\n    ↓case .some(let value) = optional {}",
            "if\n    ↓#available(macOS 13, *) {}",
            "if\n    ↓!ready {}",
            "if\n    ↓object.ready {}",
            "if\n    ↓ready() {}",
            "if\n    ↓true {}",
            "guard\n    ↓let value = optional, ready else { return }",
        ])
    )
}

private extension FirstConditionOnKeywordLineRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            check(keyword: node.ifKeyword, conditions: node.conditions)
        }

        override func visitPost(_ node: GuardStmtSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            check(keyword: node.guardKeyword, conditions: node.conditions)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            guard !node.hasError, !hasExcludedAncestor(node) else { return }
            check(keyword: node.whileKeyword, conditions: node.conditions)
        }

        private func check(keyword: TokenSyntax, conditions: ConditionElementListSyntax) {
            guard keyword.presence == .present, let condition = conditions.first,
                  let token = condition.firstToken(viewMode: .sourceAccurate), token.presence == .present,
                  !containsExcludedSyntax(conditions) else { return }

            let start = keyword.endPositionBeforeTrailingTrivia.utf8Offset
            let position = token.positionAfterSkippingLeadingTrivia
            let end = position.utf8Offset
            guard start < end, start >= 0, end <= bytes.count else { return }
            let gap = bytes[start..<end]
            guard gap.allSatisfy({ [9, 10, 13, 32].contains($0) }),
                  gap.contains(where: { $0 == 10 || $0 == 13 }) else { return }
            violations.append(position)
        }

        private func containsExcludedSyntax(_ conditions: ConditionElementListSyntax) -> Bool {
            let scanner = ConditionMacroVisitor(viewMode: .sourceAccurate)
            scanner.walk(conditions)
            return scanner.found
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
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

    final class ConditionMacroVisitor: SyntaxVisitor {
        private(set) var found = false

        override func visit(_: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }

        override func visit(_: AttributeSyntax) -> SyntaxVisitorContinueKind {
            found = true
            return .skipChildren
        }
    }
}
