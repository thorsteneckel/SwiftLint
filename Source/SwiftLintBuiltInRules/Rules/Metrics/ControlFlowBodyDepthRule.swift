import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ControlFlowBodyDepthRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 3, error: 5)

    private static let smallLimit = ["warning": 1]

    static let description = RuleDescription(
        identifier: "control_flow_body_depth",
        name: "Control Flow Body Depth",
        description: "Limit the nesting depth of selected control-flow bodies in functions and initializers",
        rationale: """
            This optional metric measures maximum syntactic nesting of `if`, `else`, `for`, `while`, `repeat`,
            `switch`, and `catch` bodies within each function or initializer. The first such body has depth one.
            Each `switch` adds one level for all its cases; each `catch` body adds one level. An `else if` continues
            at the same depth as its preceding `if`; an `if` inside an `else` block is nested. Sibling bodies are
            compared by their maximum, not added. A control expression in a condition is examined at the enclosing
            depth, not inside the body whose condition it is.

            Other constructs, including `guard`, `do`, and `defer`, add no depth; their contents
            may contain counted bodies. Closures, local types, accessors and nested callable bodies do not contribute
            to their enclosing function or initializer. Syntactically present nested functions and initializers are
            checked independently. Macro calls and their arguments are not inspected or expanded, and functions or
            initializers inside macro arguments are not checked. Functions and initializers with syntax errors
            anywhere in their declaration are skipped, including errors in nested scopes.

            Conditional-compilation directives add no level. All syntactically present branches are examined, so
            even an inactive or infeasible branch can affect the maximum. Result builders and test contexts are not
            inferred; use project exclusions where appropriate. The default warning and error thresholds of three
            and five are uncalibrated project proposals, not language requirements. A finding occurs only when the
            depth exceeds a configured threshold. No automatic correction is provided.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "func f() { if a {} }".asExample(configuration: Self.smallLimit),
            "func f() { if a {} else if b {} else {} }".asExample(configuration: Self.smallLimit),
            "func f() { if a {}; if b {} }".asExample(configuration: Self.smallLimit),
            "func f() { if a { let body = { if b {} } } }".asExample(configuration: Self.smallLimit),
            "func f() { guard ready else { if a {} }; work() }".asExample(configuration: Self.smallLimit),
            "func f() { switch value { case 0: a(); default: b() } }".asExample(configuration: Self.smallLimit),
            "func f() { do { work() } catch First.error { a() } catch { b() } }"
                .asExample(configuration: Self.smallLimit),
        ]),
        triggeringExamples: #examples([
            "↓func f() { if a { if b {} } }".asExample(configuration: Self.smallLimit),
            "↓func f() { if a {} else { if b {} } }".asExample(configuration: Self.smallLimit),
            "↓func f() { for x in values { while x.ready {} } }".asExample(configuration: Self.smallLimit),
            "↓func f() { switch value { case 0: if ready {}; default: break } }"
                .asExample(configuration: Self.smallLimit),
            "↓func f() { do { work() } catch { if ready {} } }".asExample(configuration: Self.smallLimit),
            "struct S { ↓init() { while ready { repeat { work() } while retry } } }"
                .asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension ControlFlowBodyDepthRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, !isInsideMacro(node), let body = node.body else { return }
            check(body, anchor: node.funcKeyword)
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            guard !node.hasError, !isInsideMacro(node), let body = node.body else { return }
            check(body, anchor: node.initKeyword)
        }

        private func check(_ body: CodeBlockSyntax, anchor: TokenSyntax) {
            let depth = Counter.maximumDepth(Syntax(body), depth: 0)
            for parameter in configuration.params where depth > parameter.value {
                violations.append(ReasonedRuleViolation(
                    position: anchor.positionAfterSkippingLeadingTrivia,
                    reason: "Control-flow body depth is \(depth); the limit is \(parameter.value)",
                    severity: parameter.severity
                ))
                return
            }
        }

        private func isInsideMacro(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }

    enum Counter {
        static func maximumDepth(_ node: Syntax, depth: Int) -> Int {
            guard !isIndependentScope(node), !node.is(MacroExpansionExprSyntax.self),
                  !node.is(MacroExpansionDeclSyntax.self) else { return depth }
            var maximum = depth
            for child in node.children(viewMode: .sourceAccurate) {
                let childDepth = depth + (isCountedBody(child, of: node) ? 1 : 0)
                maximum = max(maximum, maximumDepth(child, depth: childDepth))
            }
            return maximum
        }

        private static func isCountedBody(_ child: Syntax, of node: Syntax) -> Bool {
            if let conditional = node.as(IfExprSyntax.self) {
                return child.id == conditional.body.id || child.id == conditional.elseBody?.as(CodeBlockSyntax.self)?.id
            }
            if let switchExpression = node.as(SwitchExprSyntax.self) {
                return child.id == switchExpression.cases.id
            }
            if let catchClause = node.as(CatchClauseSyntax.self) {
                return child.id == catchClause.body.id
            }
            if let loop = node.as(ForStmtSyntax.self) {
                return child.id == loop.body.id
            }
            if let loop = node.as(WhileStmtSyntax.self) {
                return child.id == loop.body.id
            }
            if let loop = node.as(RepeatStmtSyntax.self) {
                return child.id == loop.body.id
            }
            return false
        }

        private static func isIndependentScope(_ node: Syntax) -> Bool {
            node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(AccessorBlockSyntax.self) ||
                node.is(ClosureExprSyntax.self) || node.is(StructDeclSyntax.self) ||
                node.is(ClassDeclSyntax.self) || node.is(EnumDeclSyntax.self) || node.is(ActorDeclSyntax.self) ||
                node.is(ProtocolDeclSyntax.self) || node.is(ExtensionDeclSyntax.self)
        }
    }
}
