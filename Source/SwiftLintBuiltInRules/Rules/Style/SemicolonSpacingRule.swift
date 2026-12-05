import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct SemicolonSpacingRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "semicolon_spacing",
        name: "Semicolon Spacing",
        description: "Use consistent spacing around same-line statement separators",
        rationale: """
            This optional project style checks a semicolon separating two adjacent items on the same physical
            line in a file, code block, switch-case body, or member list. When both gaps contain only ASCII spaces
            or tabs, it requires no whitespace before the semicolon and exactly one ASCII space after it.
            It reports once at the semicolon even if both gaps differ from that convention.

            Items with syntax errors, conditional-compilation and source-location directive boundaries, comments
            in either gap, line breaks and non-ASCII whitespace in either gap, and trailing semicolons are skipped.
            Each conditional-compilation branch is checked as written. Literal and comment text is not scanned;
            actual Swift statements inside string interpolation can be checked. A for-in body is checked like any
            other code block; this rule does not interpret invalid C-style loop headers or macro-generated code.

            Projects may intentionally avoid semicolon-separated statements entirely. A one-statement-per-line
            policy, such as multiple_statements_on_one_line where available, can report the same separator.
            Coordinate this advisory with that policy and with the chosen formatter. The rule does not rewrite
            code or offer automatic correction.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "work(); finish()",
            "work();\nfinish()",
            "work(); // note\nfinish()",
            "work() /* note */;finish()",
            "work();/* note */finish()",
            "let text = \"a;b\"",
            "let regex = #/a;b/#",
            "// work();finish()",
            "for value in values { work(value); finish() }",
        ]),
        triggeringExamples: #examples([
            "work()↓;finish()",
            "work() ↓; finish()",
            "work() ↓;\tfinish()",
            "work()↓;  finish()",
            "a()↓;b()↓;c()",
            "struct Box { let a = 1↓;let b = 2 }",
            "let closure = { a()↓;b() }",
            "for value in values { work(value)↓;finish() }",
            "#if FIRST\nwork()↓;finish()\n#else\nstart()↓;stop()\n#endif",
            "let emoji = \"😀\"↓;next()".asExample(testWrappingInString: false),
        ])
    )
}

private extension SemicolonSpacingRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            for (previous, current) in zip(node, node.dropFirst()) {
                guard let semicolon = previous.semicolon, semicolon.presence == .present,
                      !previous.hasError, !current.hasError,
                      previous.item.as(IfConfigDeclSyntax.self) == nil,
                      current.item.as(IfConfigDeclSyntax.self) == nil,
                      previous.item.as(PoundSourceLocationSyntax.self) == nil,
                      current.item.as(PoundSourceLocationSyntax.self) == nil else { continue }
                check(previousEnd: previous.item.endPositionBeforeTrailingTrivia,
                      semicolon: semicolon, currentStart: current.item.positionAfterSkippingLeadingTrivia)
            }
        }

        override func visitPost(_ node: MemberBlockItemListSyntax) {
            for (previous, current) in zip(node, node.dropFirst()) {
                guard let semicolon = previous.semicolon, semicolon.presence == .present,
                      !previous.hasError, !current.hasError,
                      previous.decl.as(IfConfigDeclSyntax.self) == nil,
                      current.decl.as(IfConfigDeclSyntax.self) == nil,
                      previous.decl.as(PoundSourceLocationSyntax.self) == nil,
                      current.decl.as(PoundSourceLocationSyntax.self) == nil else { continue }
                check(previousEnd: previous.decl.endPositionBeforeTrailingTrivia,
                      semicolon: semicolon, currentStart: current.decl.positionAfterSkippingLeadingTrivia)
            }
        }

        private func check(previousEnd: AbsolutePosition, semicolon: TokenSyntax, currentStart: AbsolutePosition) {
            let before = previousEnd.utf8Offset
            let separator = semicolon.positionAfterSkippingLeadingTrivia.utf8Offset
            let after = semicolon.endPositionBeforeTrailingTrivia.utf8Offset
            let next = currentStart.utf8Offset
            guard before >= 0, before <= separator, separator < after, after <= next, next <= bytes.count,
                  after == separator + 1, bytes[separator] == 59 else { return }
            let left = bytes[before..<separator]
            let right = bytes[after..<next]
            guard left.allSatisfy(isHorizontalWhitespace), right.allSatisfy(isHorizontalWhitespace) else { return }
            guard !left.isEmpty || !right.elementsEqual([32]) else { return }
            violations.append(semicolon.positionAfterSkippingLeadingTrivia)
        }

        private func isHorizontalWhitespace(_ byte: UInt8) -> Bool {
            byte == 32 || byte == 9
        }
    }
}
