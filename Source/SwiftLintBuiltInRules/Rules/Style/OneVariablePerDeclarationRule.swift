import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OneVariablePerDeclarationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "one_variable_per_declaration",
        name: "One Variable per Declaration",
        description: "Declare each variable binding in its own declaration",
        rationale: """
            This optional rule reports a `let` or `var` declaration containing more than one comma-separated
            binding, even when the bindings already appear on separate lines. Each binding pattern counts once,
            so tuple destructuring remains a single binding. A tuple and another comma-separated binding still
            count as multiple bindings. File-level, local, and member declarations are checked independently,
            including inside conditional-compilation branches and nested closures. Conditional bindings and
            loop patterns are not variable declarations and are not checked.

            Declarations with syntax errors are skipped. The rule does not automatically split declarations:
            shared type annotations, attributes, property wrappers, comments, and initializers require care to
            preserve meaning and trivia. When using a formatter that also checks this style, disable one of the
            checks to avoid duplicate diagnostics. Separate declarations on one line are covered by the
            multiple_statements_on_one_line rule instead.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let first = 1\nlet second = 2",
            "let first = 1; let second = 2",
            "var value: Int",
            "let (first, second) = (1, 2)",
            "let ((first, second), third) = ((1, 2), 3)",
            "for (first, second) in pairs { work(first, second) }",
            "if let first = firstValue, let second = secondValue { work(first, second) }",
            "guard let first = firstValue, let second = secondValue else { return }",
            "while let first = firstValue, let second = secondValue { work(first, second) }",
            "switch value { case let .pair(first, second): work(first, second) }",
            "let text = \"let first = 1, second = 2\"",
            "// let first = 1, second = 2\nlet first = 1",
            "#if DEBUG\nlet first = 1\n#else\nlet second = 2\n#endif",
            "func work() { let broken = }".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "↓let first = 1, second = 2",
            "↓var first = 1, second = 2, third = 3",
            "↓let first, second: Int",
            "↓let first = 1,\n    second = 2",
            "↓var first: Int = 1, second: Int = 2",
            "↓let (first, second) = (1, 2), third = 3",
            "struct Example { ↓var first = 1, second = 2 }",
            "struct Example { private(set) ↓var first = 1, second = 2 }",
            "@MainActor ↓var first = 1, second = 2",
            "func work() { ↓let first = 1, second = 2 }",
            "let closure = { ↓let first = 1, second = 2; return first + second }",
            "↓let first = 1, /* preserve this */ second = 2",
            "#if DEBUG\n↓let first = 1, second = 2\n#else\n↓var third = 3, fourth = 4\n#endif",
            "let emoji = \"😀\"\n↓let first = 1, second = 2",
            "#sourceLocation(file: \"example.swift\", line: 42)\n↓let first = 1, second = 2\n#sourceLocation()",
            "func work() { let broken = ; ↓let first = 1, second = 2 }"
                .asExample(excludeFromDocumentation: true),
        ])
    )
}

private extension OneVariablePerDeclarationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: VariableDeclSyntax) {
            guard !node.hasError, node.bindingSpecifier.presence == .present,
                  node.bindings.count > 1 else { return }
            violations.append(node.bindingSpecifier.positionAfterSkippingLeadingTrivia)
        }
    }
}
