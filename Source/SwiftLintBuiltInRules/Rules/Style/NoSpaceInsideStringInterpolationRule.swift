import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NoSpaceInsideStringInterpolationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_space_inside_string_interpolation",
        name: "No Space Inside String Interpolation",
        description: "Avoid spaces and tabs next to interpolation parentheses on the same line",
        rationale: """
            This rule checks each gap inside interpolation parentheses when the adjacent token is on the same line.
            Gaps containing comments are not checked. An interpolation with a missing parenthesis is skipped;
            other syntax errors do not prevent checking its gaps.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let text = \"\\(value)\"",
            "let text = \"\\()\"",
            "let text = \"\\( /* comment */ )\"",
            "let text = #\"\\#(value)\"#",
            "let text = ##\"\\##(value)\"##",
            "let text = \"\\( /* comment */ value)\"",
            "let text = \"\\(value /* comment */ )\"",
            "let text = \"\\\\( value )\"",
            "let text = #\"\\( value )\"#",
            "let text = ##\"\\#( value )\"##",
            "let text = \"\\(call( value ))\"",
            "let text = \"\\(value".asExample(excludeFromDocumentation: true),
            "let text = \"\"\"\n\\(\n    value\n)\n\"\"\"",
        ]),
        triggeringExamples: #examples([
            "let text = \"\\(↓ value)\"".asExample(testWrappingInString: false),
            "let text = \"\\(↓ )\"".asExample(testWrappingInString: false),
            "let text = #\"\\#(↓\t)\"#".asExample(testWrappingInString: false),
            "let text = \"\\(value↓ )\"".asExample(testWrappingInString: false),
            "let text = \"\\(↓ value↓ )\"".asExample(testWrappingInString: false),
            "let text = \"\\(↓\tvalue↓\t)\"".asExample(testWrappingInString: false),
            "let text = #\"\\#(↓ value↓ )\"#".asExample(testWrappingInString: false),
            "let text = ##\"\\##(↓ value↓ )\"##".asExample(testWrappingInString: false),
            "let text = #\"\"\"\n\\#(↓ value,\n    other↓ )\n\"\"\"#".asExample(testWrappingInString: false),
            "let text = \"\\(↓ outer(\"inner \\(↓ value↓ )\")↓ )\"".asExample(testWrappingInString: false),
            "let text = \"😀 \\(↓ value↓ )\"".asExample(testWrappingInString: false),
            "let text = \"\\(↓ call(value)↓ )\"".asExample(testWrappingInString: false),
            "let text = \"\\(↓ value /* comment */ )\"".asExample(testWrappingInString: false),
            "let text = \"\\( /* comment */ value↓ )\"".asExample(testWrappingInString: false),
            "let text = \"\"\"\r\n\\(↓ value +\r\n other↓ )\r\n\"\"\"".asExample(testWrappingInString: false),
            "let text = \"\"\"\n\\( /* first\nsecond */ value↓ )\n\"\"\"".asExample(testWrappingInString: false),
            "let text = \"\"\"\n\\(↓ value /* first\nsecond */ )\n\"\"\"".asExample(testWrappingInString: false),
            "let text = \"\\(↓ value +↓ )\"".asExample(testWrappingInString: false, excludeFromDocumentation: true),
        ])
    )
}

private extension NoSpaceInsideStringInterpolationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ExpressionSegmentSyntax) {
            let leftParen = node.leftParen
            let rightParen = node.rightParen
            guard leftParen.presence == .present, rightParen.presence == .present,
                  let next = leftParen.nextToken(viewMode: .sourceAccurate),
                  let previous = rightParen.previousToken(viewMode: .sourceAccurate) else {
                return
            }
            checkGap(from: leftParen, to: next)
            if previous.id != leftParen.id {
                checkGap(from: previous, to: rightParen)
            }
        }

        private func checkGap(from left: TokenSyntax, to right: TokenSyntax) {
            let trivia = left.trailingTrivia + right.leadingTrivia
            guard !trivia.isEmpty, trivia.allSatisfy(\.isHorizontalWhitespace) else {
                return
            }
            violations.append(left.endPositionBeforeTrailingTrivia)
        }
    }
}
