import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct CatchOnlyTestAssertionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "test_catch_assertion_without_expected_error",
        name: "Test Catch Assertion Without Expected Error",
        description: "Review a test that asserts only after catching an error",
        rationale: """
            A test that checks an error only in a `catch` block may pass without checking anything if the operation
            does not throw. Consider an explicit expected-error assertion or an explicit failure on the success path.

            This optional advisory checks only a function with a written `@Test` attribute whose final direct body
            item is a `do` statement. Earlier body items may only be simple untyped single-name `let` declarations
            initialized directly with an integer, floating-point, Boolean, or noninterpolated string literal.
            Attributes, multiple bindings, type annotations, calls, operators, and other setup expressions are excluded.
            This is a syntactic restriction; it does not prove that literal initialization has no side effects.
            The `do` body must contain only a direct `try` or `try await` call, and exactly one unpatterned `catch`
            must contain only a parenthesized `#expect` with an unlabeled first argument. Other statements, `try?`,
            `try!`, typed or conditional catches, trailing macro closures, and `#expect(throws:)` are outside this
            narrow check. Functions with syntax errors are skipped.

            Names alone do not prove that `@Test` and `#expect` are from Swift Testing, or that the operation does
            not itself record a test failure. The rule does not resolve symbols, prove control flow or evaluate the
            assertion. It supplies no automatic correction, since the intended error and any further checks require
            human review. XCTest and other test frameworks are not specifically recognized.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func check() { do { try work() } catch { #expect(error is Failure) } }",
            "@Test func check() { do { try? work() } catch { #expect(error is Failure) } }",
            """
            @Test func check() {
                do { try work(); Issue.record("Expected failure") } catch { #expect(error is Failure) }
            }
            """,
            "@Test func check() { do { try work() } catch { #expect(error is Failure) }; verify() }",
            "@Test func check() { do { try work() } catch let failure as Failure { #expect(failure.isValid) } }",
            "@Test func check() { #expect(throws: Failure.self) { try work() } }",
            "@Test func check() { let value = setup(); do { try work() } catch { #expect(error is Failure) } }",
        ]),
        triggeringExamples: #examples([
            "@Test func check() { do { try work() } ↓catch { #expect(error is Failure) } }",
            "@Test func check() async { do { try await work() } ↓catch { #expect(error is Failure) } }",
            "@Test func check() { let value = 42; do { try work(value) } ↓catch { #expect(error is Failure) } }",
        ])
    )
}

private extension CatchOnlyTestAssertionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.attributes.contains(attributeNamed: "Test"),
                  let body = node.body, let item = body.statements.last,
                  body.statements.dropLast().allSatisfy(isLiteralSetup),
                  let statement = item.item.as(DoStmtSyntax.self), statement.throwsClause == nil,
                  let attemptedItem = statement.body.statements.onlyElement,
                  let attempted = attemptedItem.item.as(TryExprSyntax.self),
                  attempted.questionOrExclamationMark == nil,
                  isDirectCall(attempted.expression),
                  let handler = statement.catchClauses.onlyElement, handler.catchItems.isEmpty,
                  let assertionItem = handler.body.statements.onlyElement,
                  let assertion = assertionItem.item.as(MacroExpansionExprSyntax.self),
                  assertion.moduleSelector == nil, assertion.macroName.text == "expect",
                  assertion.genericArgumentClause == nil,
                  assertion.leftParen?.presence == .present, assertion.rightParen?.presence == .present,
                  let firstArgument = assertion.arguments.first, firstArgument.label == nil,
                  assertion.trailingClosure == nil, assertion.additionalTrailingClosures.isEmpty else { return }
            violations.append(handler.catchKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func isLiteralSetup(_ item: CodeBlockItemSyntax) -> Bool {
            guard let declaration = item.item.as(VariableDeclSyntax.self),
                  declaration.bindingSpecifier.tokenKind == .keyword(.let),
                  declaration.attributes.isEmpty, declaration.modifiers.isEmpty,
                  let binding = declaration.bindings.onlyElement,
                  binding.pattern.is(IdentifierPatternSyntax.self), binding.typeAnnotation == nil,
                  binding.accessorBlock == nil, let value = binding.initializer?.value else { return false }
            if value.is(IntegerLiteralExprSyntax.self) || value.is(FloatLiteralExprSyntax.self) ||
                value.is(BooleanLiteralExprSyntax.self) {
                return true
            }
            guard let literal = value.as(StringLiteralExprSyntax.self) else { return false }
            return literal.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }

        private func isDirectCall(_ expression: ExprSyntax) -> Bool {
            if expression.is(FunctionCallExprSyntax.self) {
                return true
            }
            return expression.as(AwaitExprSyntax.self)?.expression.is(FunctionCallExprSyntax.self) == true
        }
    }
}
