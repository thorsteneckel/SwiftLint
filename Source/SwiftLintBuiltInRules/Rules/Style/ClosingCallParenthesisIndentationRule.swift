import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ClosingCallParenthesisIndentationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "closing_call_parenthesis_indentation",
        name: "Closing Call Parenthesis Indentation",
        description: "Align a hanging call parenthesis with the opening line's indentation",
        rationale: """
            A project may choose to align a hanging call parenthesis with the indentation of the line containing
            the opening parenthesis. This optional style checks function calls with at least one argument only
            when the first argument starts on a later line and the closing parenthesis is the first non-space
            character on its line. Indentation is compared as spaces; lines with tabs or other leading whitespace
            are skipped. A UTF-8 byte order mark at the beginning of the file is ignored. Nested calls are checked
            independently.

            Calls with a first argument on the opening line, same-line closing parentheses, empty argument lists,
            malformed calls, macro or attributed contexts, function declarations, and grouped expressions are
            outside this check. A formatter may already enforce this style. This rule does not provide a correction.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "call(1, 2)",
            "call(\n    first: 1,\n    second: 2\n)",
            "    call(\n        first: 1\n    )",
            "call(first: 1,\n     second: 2\n     )",
            "call(\n    first: 1)",
            "call(\n)",
            "call(\n    first: 1\n    /* comment */ )",
            "\tcall(\n\t    first: 1\n\t    )".asExample(testWrappingInString: false),
            "#example(call(\n    first: 1\n    ))",
            "@Example var x = call(\n    first: 1\n    )",
            "call(\n    first: 1".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "call(\n    first: 1,\n    second: 2\n    ↓)",
            "    call(\n        first: 1\n      ↓)",
            "call(\n    inner(\n        value: 1\n      ↓)\n)",
            "let x = call(\n    first: 1\n    ↓) { work() }",
            "let emoji = \"😀\"; call(\n    value: 1\n    ↓)"
                .asExample(testWrappingInString: false),
        ])
    )
}

private extension ClosingCallParenthesisIndentationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let opening = node.leftParen, let closing = node.rightParen,
                  opening.presence == .present, closing.presence == .present,
                  let first = node.arguments.first, !isInsideExcludedContext(node) else { return }
            let openingOffset = opening.positionAfterSkippingLeadingTrivia.utf8Offset
            let firstOffset = first.positionAfterSkippingLeadingTrivia.utf8Offset
            let closingOffset = closing.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let openingLine = lineStart(openingOffset), let firstLine = lineStart(firstOffset),
                  let closingLine = lineStart(closingOffset), openingLine < firstLine, firstLine <= closingLine,
                  let expected = indentation(at: openingLine, before: openingOffset, requireOnlySpaces: false),
                  let actual = indentation(at: closingLine, before: closingOffset, requireOnlySpaces: true),
                  expected != actual else { return }
            violations.append(closing.positionAfterSkippingLeadingTrivia)
        }

        private func lineStart(_ offset: Int) -> Int? {
            guard offset >= 0, offset <= bytes.count else { return nil }
            var index = offset
            while index > 0, bytes[index - 1] != 10, bytes[index - 1] != 13 {
                index -= 1
            }
            return index
        }

        private func indentation(at start: Int, before end: Int, requireOnlySpaces: Bool) -> Int? {
            guard start <= end, end <= bytes.count else { return nil }
            var index = start
            if start == 0, end >= 3, bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
                index = 3
            }
            let indentationStart = index
            while index < end, bytes[index] == 32 {
                index += 1
            }
            if index < end, beginsWithUnsupportedWhitespace(at: index, before: end) {
                return nil
            }
            if requireOnlySpaces, index != end {
                return nil
            }
            return index - indentationStart
        }

        private func beginsWithUnsupportedWhitespace(at index: Int, before end: Int) -> Bool {
            let first = bytes[index]
            if first < 0x80 {
                return (9...13).contains(first)
            }
            var iterator = bytes[index..<end].makeIterator()
            var decoder = UTF8()
            switch decoder.decode(&iterator) {
            case let .scalarValue(scalar): return scalar.properties.isWhitespace
            case .emptyInput, .error: return true
            }
        }

        private func isInsideExcludedContext(_ node: some SyntaxProtocol) -> Bool {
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
