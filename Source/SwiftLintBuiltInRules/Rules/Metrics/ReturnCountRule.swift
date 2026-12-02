import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ReturnCountRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 6)

    private static let smallLimit = ["warning": 1]

    static let description = RuleDescription(
        identifier: "return_count",
        name: "Return Count",
        description: "Limit the number of explicit returns in a callable body",
        rationale: """
            This optional metric counts explicit `return` statements separately for each function, initializer,
            deinitializer, accessor, implicit property or subscript getter, and closure body. Returns in nested
            callable bodies do not increase the enclosing body's count. A return inside a `guard` else body counts
            toward the total; the diagnostic also reports how many such returns the body contains, to help review
            early exits separately. Implicit expression returns, `throw`, and unexpanded macro output are not counted.

            The default warning threshold of six is a configurable project proposal, not a required style. A
            violation occurs only when the count exceeds the configured warning or error threshold. This syntax-only
            metric bounds the count across syntactically visible conditional-compilation alternatives. It reports
            a possible violation when the upper bound exceeds a threshold, even if some builds are below it. An
            omitted `#else` permits zero returns in that conditional block. Independent directives are combined
            without resolving build flags or correlations, so the upper bound may not be reachable in any build.
            Every syntactically present callable is checked, including one inside an inactive enclosing branch.
            The total and guard-else ranges are independent bounds, not necessarily a jointly reachable pair.
            Bodies with syntax errors are skipped. Result builders, generated files, and test contexts are not
            inferred; use SwiftLint exclusions where appropriate. The rule does not correct source code.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "func f() -> Int { return 1 }".asExample(configuration: Self.smallLimit),
            "func f() -> Int { 1 }".asExample(configuration: Self.smallLimit),
            "func f() { let nested = { if x { return 1 }; return 2 }; return }"
                .asExample(configuration: ["warning": 2]),
            "func f() { func nested() { return }; return }".asExample(configuration: Self.smallLimit),
            "var value: Int { get { return 1 } }".asExample(configuration: Self.smallLimit),
            "let result = { if x { return 1 }; return 2 }".asExample(configuration: ["warning": 2]),
            "func f() -> Int {\n#if DEBUG\nreturn 1\n#else\nreturn 2\n#endif\n}"
                .asExample(configuration: Self.smallLimit),
        ]),
        triggeringExamples: #examples([
            "↓func f() -> Int { if x { return 1 }; return 2 }".asExample(configuration: Self.smallLimit),
            "↓func f() { guard x else { return }; return }".asExample(configuration: Self.smallLimit),
            "let result = ↓{ if x { return 1 }; return 2 }".asExample(configuration: Self.smallLimit),
            "var value: Int { ↓get { if x { return 1 }; return 2 } }"
                .asExample(configuration: Self.smallLimit),
            "var value: Int ↓{ if x { return 1 }; return 2 }".asExample(configuration: Self.smallLimit),
            "↓func f() -> Int {\n#if DEBUG\nreturn 1\nreturn 2\n#else\nreturn 3\n#endif\n}"
                .asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension ReturnCountRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            if let body = node.body {
                check(body, anchor: node.funcKeyword)
            }
        }

        override func visitPost(_ node: InitializerDeclSyntax) {
            if let body = node.body {
                check(body, anchor: node.initKeyword)
            }
        }

        override func visitPost(_ node: DeinitializerDeclSyntax) {
            if let body = node.body {
                check(body, anchor: node.deinitKeyword)
            }
        }

        override func visitPost(_ node: AccessorDeclSyntax) {
            if let body = node.body {
                check(body, anchor: node.accessorSpecifier)
            }
        }

        override func visitPost(_ node: AccessorBlockSyntax) {
            guard !node.hasError, case let .getter(items) = node.accessors else { return }
            check(items, anchor: node.leftBrace)
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            guard !node.hasError else { return }
            check(node.statements, anchor: node.leftBrace)
        }

        private func check(_ body: some SyntaxProtocol, anchor: TokenSyntax) {
            guard !body.hasError else { return }
            let bounds = ReturnBoundsCounter.count(Syntax(body))
            for parameter in configuration.params where bounds.maximum > parameter.value {
                let counts: String
                if bounds.minimum == bounds.maximum, bounds.minimumGuard == bounds.maximumGuard {
                    counts = "\(bounds.maximum) explicit returns (\(bounds.maximumGuard) in guard else)"
                } else {
                    counts = "\(bounds.minimum)...\(bounds.maximum) possible explicit returns and " +
                             "\(bounds.minimumGuard)...\(bounds.maximumGuard) in guard else " +
                             "(independently bounded ranges)"
                }
                let reason = "Body has \(counts); the limit is \(parameter.value)"
                violations.append(ReasonedRuleViolation(
                    position: anchor.positionAfterSkippingLeadingTrivia,
                    reason: reason,
                    severity: parameter.severity
                ))
                return
            }
        }
    }

    struct ReturnBoundsCounter {
        var minimum = 0
        var maximum = 0
        var minimumGuard = 0
        var maximumGuard = 0

        static func count(_ node: Syntax, inGuardElse: Bool = false) -> Self {
            if node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(AccessorBlockSyntax.self) ||
                node.is(ClosureExprSyntax.self) {
                return Self()
            }
            if let conditional = node.as(IfConfigDeclSyntax.self) {
                var alternatives = conditional.clauses.map { clause in
                    clause.elements.map { count(Syntax($0), inGuardElse: inGuardElse) } ?? Self()
                }
                if !conditional.clauses.contains(where: { $0.poundKeyword.tokenKind == .poundElse }) {
                    alternatives.append(Self())
                }
                return Self(
                    minimum: alternatives.map(\.minimum).min() ?? 0,
                    maximum: alternatives.map(\.maximum).max() ?? 0,
                    minimumGuard: alternatives.map(\.minimumGuard).min() ?? 0,
                    maximumGuard: alternatives.map(\.maximumGuard).max() ?? 0
                )
            }

            let guardBodyID = node.as(GuardStmtSyntax.self)?.body.id
            let guardCount = node.is(ReturnStmtSyntax.self) && inGuardElse ? 1 : 0
            let returnCount = node.is(ReturnStmtSyntax.self) ? 1 : 0
            var result = Self(
                minimum: returnCount,
                maximum: returnCount,
                minimumGuard: guardCount,
                maximumGuard: guardCount
            )
            for child in node.children(viewMode: .sourceAccurate) {
                let childBounds = count(child, inGuardElse: inGuardElse || child.id == guardBodyID)
                result.minimum += childBounds.minimum
                result.maximum += childBounds.maximum
                result.minimumGuard += childBounds.minimumGuard
                result.maximumGuard += childBounds.maximumGuard
            }
            return result
        }
    }
}
