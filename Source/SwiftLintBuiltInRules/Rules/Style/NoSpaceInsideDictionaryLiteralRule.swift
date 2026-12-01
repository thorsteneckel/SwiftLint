import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NoSpaceInsideDictionaryLiteralRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_space_inside_dictionary_literal",
        name: "No Space Inside Dictionary Literal",
        description: "Avoid spaces and tabs next to dictionary literal brackets on the same line",
        rationale: """
            Keep each bracket of a dictionary literal next to its adjacent token on the same line. The colon rule
            separately checks spacing around the colon; both rules may report the same space in an empty dictionary
            literal. A gap containing a comment is not checked, but the other gap can still be reported. Literals
            with syntax errors, including errors in child nodes, are not checked.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let values = [\"key\": value]",
            "let values: [String: Int] = [:]",
            "let values: [ String : Int ] = [:]",
            "let values = [ one, two ]",
            "let value = values[ key ]",
            "let value = values?[ key ]",
            "let text = \"[ key: value ]\"",
            "let values = [ /* comment */ \"key\": value]",
            "let values = [\"key\": value /* comment */ ]",
            "let values = [ /* comment */ : /* comment */ ]",
            "let values = [ \"key\": value".asExample(excludeFromDocumentation: true),
            "let values = [ \"key\": ]".asExample(excludeFromDocumentation: true),
            "let values = [ \"key\": value + ]".asExample(excludeFromDocumentation: true),
            "let values = [ \"key\": [1, , 2] ]".asExample(excludeFromDocumentation: true),
            "let values = [ /* first\nsecond */ \"key\": value]",
            "let values = [\"key\": value /* first\r\nsecond */ ]",
            """
            let values = [
                "first": first,
                "second": second
            ]
            """,
        ]),
        triggeringExamples: #examples([
            "let values = [↓ \"key\": value]",
            "let values = [\"key\": value↓ ]",
            "let values = [↓ \"key\": value↓ ]",
            "let values: [String: Int] = [↓ :]",
            "let values: [String: Int] = [:↓ ]",
            "let values: [String: Int] = [↓ :↓ ]",
            "let values: [String: Int] = [↓\t:↓\t]".asExample(excludeFromDocumentation: true),
            "let values: [String: Int] = [↓ \t:↓\t ]".asExample(excludeFromDocumentation: true),
            "let values = [↓ \t\"key\": value]".asExample(excludeFromDocumentation: true),
            "let values = [\"key\": value↓\t ]".asExample(excludeFromDocumentation: true),
            "let values = [↓ \"first\": first,\r\n \"second\": second↓ ]",
            "let values = [ /* first\nsecond */ \"key\": value↓ ]",
            "let values = [↓ \"key\": value /* first\nsecond */ ]",
            "let values = [↓ \"key\": value /* comment */ ]",
            "let values = [ /* comment */ \"key\": value↓ ]",
            "let values = [↓ \"key\": [↓ \"inner\": value↓ ]↓ ]",
            "let emoji = \"😀\"; let values = [↓ \"key\": value↓ ]",
            "let text = \"\\([↓ \"key\": value↓ ])\"".asExample(testWrappingInString: false),
            """
            let values = [
                "key": [↓ "inner": value↓ ]
            ]
            """,
            """
            let values = [↓ "first": first,
                "second": second
            ]
            """,
            """
            let values = [
                "first": first,
                "second": second↓ ]
            """,
        ])
    )
}

private extension NoSpaceInsideDictionaryLiteralRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: DictionaryExprSyntax) {
            let leftSquare = node.leftSquare
            let rightSquare = node.rightSquare
            guard !node.hasError, leftSquare.presence == .present, rightSquare.presence == .present,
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
