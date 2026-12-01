import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NoSpaceInsideSubscriptsRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "no_space_inside_subscripts",
        name: "No Space Inside Subscripts",
        description: "Avoid spaces and tabs next to subscript brackets on the same line",
        rationale: """
            This rule checks each bracket gap in subscript calls when the adjacent token is on the same line,
            including calls with no arguments. Subscript components in key paths and gaps containing comments are
            not checked. A call with a missing bracket is skipped; other syntax errors do not prevent checking its
            bracket gaps.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let value = values[index]",
            "let value = values?[index]",
            "let value = matrix[row, column]",
            "let value = values[start...end]",
            "let value = dictionary[key, default: value]",
            "let value = object.member[index].member",
            "let value = values[ /* comment */ index]",
            "let value = values[index /* comment */ ]",
            "let values = [ first, second ]",
            "let values = [ key: value ]",
            "let values: [ Int ] = []",
            "let path = \\Container.[ index ]",
            "let text = \"values[ index ]\"",
            "let value = A()[]",
            "let value = A()[ /* comment */ ]",
            "let value = values[ index".asExample(excludeFromDocumentation: true),
            """
            let value = matrix[
                row,
                column
            ]
            """,
        ]),
        triggeringExamples: #examples([
            "let value = values[↓ index]",
            "let value = A()[↓ ]",
            "let value = A()[↓\t]",
            "let value = values[index↓ ]",
            "let value = values[↓ index↓ ]",
            "let value = values[↓\tindex↓\t]",
            "let value = values[↓ \tindex]",
            "let value = values?[↓ index↓ ]",
            "let value = matrix[↓ row, column↓ ]",
            "let value = dictionary[↓ key, default: value↓ ]",
            "let value = object.member[↓ index↓ ].member",
            "let value = matrix[↓ row,\r\n column↓ ]",
            "let value = values[ /* first\nsecond */ index↓ ]",
            "let value = values[↓ index /* first\nsecond */ ]",
            "let value = values[↓ start ... end↓ ]",
            "let value = values[↓ indices[↓ index↓ ]↓ ]",
            "let value = values[↓ index /* comment */ ]",
            "let value = values[ /* comment */ index↓ ]",
            "let emoji = \"😀\"; let value = values[↓ index↓ ]",
            "let value = values[↓ index +↓ ]".asExample(excludeFromDocumentation: true),
            "let text = \"\\(values[↓ index↓ ])\"".asExample(testWrappingInString: false),
            "let text = #\"\\#(A()[↓ ])\"#".asExample(testWrappingInString: false),
            """
            let value = matrix[
                indices[↓ index↓ ]
            ]
            """,
            """
            let value = values[↓ makeIndex(
                input)↓ ]
            """,
            """
            let value = matrix[↓ row,
                column
            ]
            """,
            """
            let value = matrix[
                row,
                column↓ ]
            """,
        ])
    )
}

private extension NoSpaceInsideSubscriptsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: SubscriptCallExprSyntax) {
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
