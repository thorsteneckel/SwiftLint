import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DuplicateTestLiteralArgumentRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_test_literal_argument",
        name: "Duplicate Test Literal Argument",
        description: "Review repeated literal spellings in test argument arrays",
        rationale: """
            This optional advisory reports the second and later occurrences of exactly the same literal spelling
            in one direct array literal or in each of two direct array literals supplied to an `@Test` or
            `@Testing.Test` function attribute. Two arrays are treated as written Cartesian sources, and compared
            independently only if each contains an element that is not a parameter-pack expansion. If either is
            empty or consists solely of pack expansions, neither is checked. Each attribute is checked independently.
            The comparison uses exact UTF-8 bytes and covers integer, floating-point, Boolean, nil, and non-interpolated
            string literals. Comments and whitespace outside literals are ignored. Other expressions, including
            negative numbers, interpolated strings, tuples, `zip`, non-array sources, and more than two argument
            collections, are not compared. Syntax errors in the attribute cause the attribute to be skipped.

            This is a source review aid, not a proof that test values or test cases are equal. Literal types and
            initializers can have custom behavior, and repetitions may be intentional. The rule does not resolve
            whether the attribute name denotes Swift Testing or another macro. It examines the syntax in all
            compilation branches and does not expand macros. No automatic correction is offered.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "@Test(arguments: [1, 2]) func test(_ value: Int) {}",
            "@Test(arguments: [1, 01]) func test(_ value: Int) {}",
            "@Test(arguments: [-1, -1]) func test(_ value: Int) {}",
            "@Test(arguments: [1, 1], []) func test(_ a: Int, _ b: Int) {}",
            "@Test(arguments: [1, 1], [repeat each values]) func test(_ a: Int, _ b: Int) {}",
            "@Test(arguments: zip([1, 1], [2, 2])) func test(_ a: Int, _ b: Int) {}",
            "@Other.Test(arguments: [1, 1]) func test(_ value: Int) {}",
            "@Test(arguments: [1, 1]) var value: Int",
            "@Test(arguments: [1, 1] func test(_ value: Int) {}".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "@Test(arguments: [1, ↓1]) func test(_ value: Int) {}",
            "@Testing.Test(arguments: [true, false, ↓true, ↓true]) func test(_ value: Bool) {}",
            "@Test(.enabled(if: true), arguments: [\"x\", /* note */ ↓\"x\"]) func test(_ value: String) {}",
            "@Test(arguments: [nil, ↓nil]) func test(_ value: Int?) {}",
            "@Test(arguments: [1, ↓1], [2, ↓2]) func test(_ a: Int, _ b: Int) {}",
        ])
    )
}

private extension DuplicateTestLiteralArgumentRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: AttributeSyntax) {
            let name = node.attributeName.trimmedDescription
            guard !node.hasError, name == "Test" || name == "Testing.Test",
                  node.parent?.parent?.is(FunctionDeclSyntax.self) == true,
                  case let .argumentList(argumentList) = node.arguments else { return }
            let arguments = Array(argumentList)
            guard let index = arguments.firstIndex(where: { $0.label?.text == "arguments" }),
                  arguments.filter({ $0.label?.text == "arguments" }).count == 1,
                  let first = arguments[index].expression.as(ArrayExprSyntax.self), !first.hasError else { return }
            let following = arguments.dropFirst(index + 1)
            if following.isEmpty {
                check(first, source: nil)
            } else if following.count == 1, let argument = following.first, argument.label == nil,
                      let second = argument.expression.as(ArrayExprSyntax.self), !second.hasError,
                      hasFixedElement(first), hasFixedElement(second) {
                check(first, source: 1)
                check(second, source: 2)
            }
        }

        private func hasFixedElement(_ array: ArrayExprSyntax) -> Bool {
            array.elements.contains { !$0.expression.is(PackExpansionExprSyntax.self) }
        }

        private func check(_ array: ArrayExprSyntax, source: Int?) {
            var seen = Set<[UInt8]>()
            for element in array.elements {
                let expression = element.expression
                guard isSimpleLiteral(expression) else { continue }
                if !seen.insert(Array(expression.trimmedDescription.utf8)).inserted {
                    let reason = source.map { "Repeated literal spelling in test argument source \($0)" }
                    violations.append(ReasonedRuleViolation(
                        position: expression.positionAfterSkippingLeadingTrivia,
                        reason: reason
                    ))
                }
            }
        }

        private func isSimpleLiteral(_ expression: ExprSyntax) -> Bool {
            if expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
                expression.is(BooleanLiteralExprSyntax.self) || expression.is(NilLiteralExprSyntax.self) {
                return true
            }
            guard let string = expression.as(StringLiteralExprSyntax.self) else { return false }
            return string.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
    }
}
