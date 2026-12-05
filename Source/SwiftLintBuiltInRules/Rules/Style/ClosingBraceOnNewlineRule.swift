import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ClosingBraceOnNewlineRule: Rule {
    var configuration = ClosingBraceOnNewlineConfiguration()

    static let description = RuleDescription(
        identifier: "closing_brace_on_newline",
        name: "Closing Brace On Newline",
        description: "Place the closing brace of a function or closure body on its own line",
        rationale: """
            This optional style checks function, initializer, deinitializer, accessor, implicit getter and closure
            bodies. By default, empty bodies and bodies whose braces are on the same line are allowed; these
            exceptions can be configured independently; reporting a single-line empty body requires disabling both.
            Empty means the syntax contains no body items, even if it
            contains comments. Only spaces and tabs may precede a checked closing brace on its line. Comments and
            compiler directives are not moved or ignored. Tokens following the brace, such as a comma, parenthesis,
            or chained call, do not affect the check. Indentation is a separate concern and this rule does not
            provide automatic correction. Incomplete bodies with syntax errors are skipped.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func work() { action() }",
            "func work() {\n    action()\n}",
            "func work() {\r\n    action()\r\n}",
            "func work() {\n    // comment\n}",
            "func work() { /* empty */ }",
            "let result = values.map { value in\n    value + 1\n}.count",
            "let callback = { [weak owner]\n    (value: Int) in\n    consume(owner, value)\n}",
            "let callback = { [weak owner]\n    () in }",
            "if condition { let callback = {\n    action()\n} } else { fallback() }",
            "func work() {\n#if DEBUG\n    action()\n#endif\n}",
            "func work() {\n#if DEBUG\n    action()\n#else\n    finish()\n#endif\n}",
            "func work() {\n#sourceLocation(file: \"generated.swift\", line: 42)\n    action()\n}\n#sourceLocation()",
            "func work() {\n    let text = \"\"\"\n    text\n    \"\"\"\n}",
            "if condition {\n    action() }",
            "func work() { action() }".asExample(configuration: ["allow_single_line": true]),
            "func work() { /* empty */ }".asExample(configuration: ["allow_empty": true, "allow_single_line": false]),
            "func work() { /* empty */ }".asExample(configuration: [
                "allow_empty": true,
                "allow_single_line": true,
            ]),
            "func work() { /* empty */ }".asExample(configuration: [
                "allow_empty": false,
                "allow_single_line": true,
            ]),
            "func work() {\n    /* empty */ }".asExample(configuration: [
                "allow_empty": true,
                "allow_single_line": true,
            ]),
            "func work() {\n    /* empty */ }".asExample(configuration: [
                "allow_empty": true,
                "allow_single_line": false,
            ]),
            "struct S { subscript(i: Int) -> Int {\n    i\n} }",
            "struct S { subscript(i: Int) -> Int { get {\n    i\n} } }",
            "struct S { var value = 0 { willSet {\n    observe()\n} didSet {\n    observe()\n} } }",
            "func work() {\r    action()\r}",
            "func work() {\n    /* outer\n       /* inner */\n    */\n}",
            "func work() { action(".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "func work() {\n    action() ↓}",
            "func work() {\r\n    action() ↓}",
            "func work() {\n    action() /* comment */ ↓}",
            "func work() {\n    action()\n    /* comment */ ↓}",
            "class C { init() {\n    action() ↓}; deinit {\n    action() ↓} }",
            "var value: Int {\n    1 ↓}",
            "var value: Int { get {\n    1 ↓} }",
            "let value = values.map { value in\n    value + 1 ↓}.count",
            "let call = values.map({ value in\n    value + 1 ↓})",
            "let callback = { [weak owner]\n    (value: Int) in value ↓}",
            "let callback = { [weak owner]\n    () in ↓}".asExample(configuration: ["allow_empty": false]),
            "let callback = { () in ↓}".asExample(configuration: [
                "allow_empty": false,
                "allow_single_line": false,
            ]),
            "func work() {\n#if DEBUG\n    action()\n#endif\n    finish() ↓}",
            "func work() {\n#if DEBUG\n    action()\n#else\n    finish()\n#endif\n    cleanup() ↓}",
            "func work() {\n#sourceLocation(file: \"generated.swift\", line: 42)\n    action() ↓}\n#sourceLocation()",
            "func work() {\n    let text = \"\"\"\n    text\n    \"\"\" ↓}",
            "func work() { action() ↓}".asExample(configuration: ["allow_single_line": false]),
            "func work() { /* empty */ ↓}".asExample(configuration: [
                "allow_empty": false,
                "allow_single_line": false,
            ]),
            "func work() {\n    /* empty */ ↓}".asExample(configuration: ["allow_empty": false]),
            "func work() {\n    /* empty */ ↓}".asExample(configuration: [
                "allow_empty": false,
                "allow_single_line": true,
            ]),
            "func work() {\n    /* empty */ ↓}".asExample(configuration: [
                "allow_empty": false,
                "allow_single_line": false,
            ]),
            "struct S { subscript(i: Int) -> Int {\n    i ↓} }",
            "struct S { subscript(i: Int) -> Int { get {\n    i ↓} } }",
            "struct S { var value = 0 { willSet {\n    observe() ↓} didSet {\n    observe() ↓} } }",
            "func work() {\n    let callback = {\n        action() ↓}\n    callback() ↓}",
            "func work() {\r    action() ↓}",
            "let emoji = \"😀\"; func work() {\n    action() ↓}",
        ])
    )
}

private extension ClosingBraceOnNewlineRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: CodeBlockSyntax) {
            switch node.parent?.kind {
            case .functionDecl, .initializerDecl, .deinitializerDecl, .accessorDecl:
                check(opening: node.leftBrace, closing: node.rightBrace,
                      empty: node.statements.isEmpty, hasError: node.hasError)
            default:
                break
            }
        }

        override func visitPost(_ node: AccessorBlockSyntax) {
            guard case let .getter(items) = node.accessors else { return }
            check(opening: node.leftBrace, closing: node.rightBrace, empty: items.isEmpty, hasError: node.hasError)
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            check(opening: node.leftBrace, closing: node.rightBrace,
                  empty: node.statements.isEmpty, hasError: node.hasError)
        }

        private func check(opening: TokenSyntax, closing: TokenSyntax, empty: Bool, hasError: Bool) {
            guard !hasError, opening.presence == .present, closing.presence == .present,
                  !(empty && configuration.allowEmpty) else { return }
            let position = closing.positionAfterSkippingLeadingTrivia
            if configuration.allowSingleLine,
               locationConverter.location(for: opening.positionAfterSkippingLeadingTrivia).line ==
                locationConverter.location(for: position).line {
                return
            }
            let offset = position.utf8Offset
            guard offset > 0, offset <= bytes.count else { return }
            let prefix = bytes[..<offset].reversed().prefix { $0 != 10 && $0 != 13 }
            if prefix.contains(where: { $0 != 32 && $0 != 9 }) {
                violations.append(position)
            }
        }
    }
}
