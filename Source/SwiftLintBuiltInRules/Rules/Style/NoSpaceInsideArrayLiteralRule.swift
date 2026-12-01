import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NoSpaceInsideArrayLiteralRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_space_inside_array_literal",
        name: "No Space Inside Array Literal",
        description: "Avoid spaces and tabs next to array literal brackets on the same line",
        rationale: """
            This rule checks each gap immediately inside array literal brackets when the adjacent token is on the
            same line. A gap containing a comment is not checked. An array with a missing bracket is skipped; other
            syntax errors do not prevent checking its bracket gaps.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let values = [1, 2]",
            "let values: [Int] = []",
            "let values: [ Int ] = []",
            "let value = values[ 0 ]",
            "let value = values?[ 0 ]",
            "let values = [ \"key\": value ]",
            "let values = [ : ]",
            "let text = \"[ value ]\"",
            "let values = [ /* comment */ value]",
            "let values = [value /* comment */ ]",
            "let values = [ /* comment */ ]",
            "let values = [ value".asExample(excludeFromDocumentation: true),
            "let values = [ /* first\nsecond */ value]",
            "let values = [value /* first\r\nsecond */ ]",
            """
            let values = [
                first,
                second
            ]
            """,
        ]),
        triggeringExamples: #examples([
            "let values = [↓ value]",
            "let values = [value↓ ]",
            "let values = [↓ value↓ ]",
            "let values = [↓ ]",
            "let values = [↓\t]",
            "let values = [↓ \t]",
            "let values = [↓\tvalue↓\t]",
            "let values = [↓ \tvalue]",
            "let values = [value↓\t ]",
            "let values = [↓ value,\r\n other↓ ]",
            "let values = [↓ [↓ value↓ ]↓ ]",
            "let values = [[↓ first↓ ], [↓ second↓ ]]",
            "let values = [↓ call(value)↓ ]",
            "let values = [↓ values[ 0 ]↓ ]",
            "let text = \"\\([↓ value↓ ])\"".asExample(testWrappingInString: false),
            "let values = [↓ value /* comment */ ]",
            "let values = [ /* comment */ value↓ ]",
            "let values = [ /* first\nsecond */ value↓ ]",
            "let values = [↓ value /* first\nsecond */ ]",
            "let emoji = \"😀\"; let values = [↓ value↓ ]",
            "let values = [↓ value, , other↓ ]".asExample(excludeFromDocumentation: true),
            "let values = [↓ value +↓ ]".asExample(excludeFromDocumentation: true),
            """
            let values = [
                [↓ value↓ ]
            ]
            """,
            """
            let values = [↓ first,
                second↓ ]
            """,
            """
            let values = [↓ first,
                second
            ]
            """,
            """
            let values = [
                first,
                second↓ ]
            """,
        ])
    )
}

private extension NoSpaceInsideArrayLiteralRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ArrayExprSyntax) {
            let leftSquare = node.leftSquare
            let rightSquare = node.rightSquare
            guard leftSquare.presence == .present, rightSquare.presence == .present,
                  let next = leftSquare.nextToken(viewMode: .sourceAccurate),
                  let previous = rightSquare.previousToken(viewMode: .sourceAccurate) else {
                return
            }
            checkGap(from: leftSquare, to: next)
            if previous.id != leftSquare.id {
                checkGap(from: previous, to: rightSquare)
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
