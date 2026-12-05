import Foundation
import SwiftLintCore
import SwiftOperators
import SwiftSyntax

@SwiftSyntaxRule(foldExpressions: true, optIn: true)
struct ABCSizeRule: Rule {
    var configuration = ABCSizeConfiguration()

    private static let limit = ["maximum_size": 2]

    static let description = RuleDescription(
        identifier: "abc_size",
        name: "ABC Size",
        description: "Measure the assignments, calls and conditions in each callable body.",
        rationale: """
            ABC size is the Euclidean length of the vector (assignments, branches, conditions). Assignments count
            initialized bindings, optional bindings, `=` and standard compound assignments. Branches count written
            calls, including initializer, optional and chained calls. Conditions count each `if`, `guard` or `while`
            condition element, `for`, `repeat`, `catch`, non-default switch case, `where` filter, ternary and
            short-circuit `&&` or `||`. Comparisons do not add another condition to a predicate.

            Functions, initializers, deinitializers, accessors and closures are measured independently. All written
            `#if` alternatives count. Macro expansions and nested declarations are excluded from the enclosing
            count. Set `maximum_size` to `0` to collect nonzero measurements, then set a project-specific limit.
            The rule only issues diagnostics when this option is configured.
            """,
        kind: .metrics,
        nonTriggeringExamples: [
            "func run() { prepare(); work(); finish() }".asExample(),
            "func run() { prepare(); work() }".asExample(configuration: limit),
            "func run() { let item = make(); use(item) }".asExample(configuration: ["maximum_size": 3]),
        ],
        triggeringExamples: [
            "func ↓run() { prepare(); work(); finish() }".asExample(configuration: limit),
            "func ↓run(_ ready: Bool) { if ready { start(); finish() } }".asExample(configuration: limit),
        ]
    )
}

private extension ABCSizeRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            configuration.maximumSize == nil ? .skipChildren : .visitChildren
        }

        override func visit(_: MacroExpansionExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_: MacroExpansionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visitPost(_ node: FunctionDeclSyntax) {
            check(node.body?.statements, at: node.name)
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            check(node.body?.statements, at: node.initKeyword)
        }

        override func visitPost(_ node: DeinitializerDeclSyntax) {
            check(node.body?.statements, at: node.deinitKeyword)
        }

        override func visitPost(_ node: AccessorDeclSyntax) {
            check(node.body?.statements, at: node.accessorSpecifier)
        }

        override func visitPost(_ node: AccessorBlockSyntax) {
            if case let .getter(statements) = node.accessors {
                check(statements, at: node.leftBrace)
            }
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            check(node.statements, at: node.leftBrace)
        }

        private func check(_ statements: CodeBlockItemListSyntax?, at token: TokenSyntax) {
            guard let statements, let maximum = configuration.maximumSize else { return }
            let counter = Counter(viewMode: .sourceAccurate)
            counter.walk(statements)
            guard counter.size > Double(maximum) else { return }
            let size = String(format: "%.2f", counter.size)
            violations.append(ReasonedRuleViolation(
                position: token.positionAfterSkippingLeadingTrivia,
                reason: "ABC size \(size) exceeds \(maximum) " +
                    "(assignments: \(counter.assignments), calls: \(counter.calls), conditions: \(counter.conditions))"
            ))
        }
    }

    final class Counter: SyntaxAnyVisitor {
        private(set) var assignments = 0
        private(set) var calls = 0
        private(set) var conditions = 0

        var size: Double {
            hypot(Double(assignments), hypot(Double(calls), Double(conditions)))
        }

        override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
            switch node.as(SyntaxEnum.self) {
            case .actorDecl, .classDecl, .enumDecl, .structDecl, .protocolDecl, .extensionDecl, .closureExpr,
                 .functionDecl, .initializerDecl, .deinitializerDecl, .accessorBlock, .macroExpansionExpr,
                 .macroExpansionDecl:
                return .skipChildren
            case let .patternBinding(binding) where binding.initializer != nil: assignments += 1
            case .optionalBindingCondition: assignments += 1
            case let .infixOperatorExpr(infix): countOperator(infix.operator)
            case .functionCallExpr: calls += 1
            case .conditionElement, .forStmt, .repeatStmt, .catchClause, .switchCaseLabel, .whereClause, .ternaryExpr:
                conditions += 1
            default: break
            }
            return .visitChildren
        }

        private func countOperator(_ expression: ExprSyntax) {
            if expression.is(AssignmentExprSyntax.self) {
                assignments += 1
            } else if let name = expression.as(BinaryOperatorExprSyntax.self)?.operator.text {
                if name == "&&" || name == "||" {
                    conditions += 1
                } else if OperatorTable.standardOperators.infixOperator(named: name)?.precedenceGroup
                            == "AssignmentPrecedence" {
                    assignments += 1
                }
            }
        }
    }
}
