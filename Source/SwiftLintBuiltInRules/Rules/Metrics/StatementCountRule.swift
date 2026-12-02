import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct StatementCountRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 20)

    private static let smallLimit = ["warning": 2]

    static let description = RuleDescription(
        identifier: "statement_count",
        name: "Statement Count",
        description: "Limit the number of statements in a callable body",
        rationale: """
            This optional metric counts syntactic code-block items in functions, initializers, deinitializers,
            accessors, implicit property and subscript getters, and closures. Each statement, standalone expression,
            and local variable declaration counts once; a declaration with multiple bindings still counts once.
            Other declarations, switch case labels, catch clauses, and conditional-compilation directives do not
            themselves count. A control-flow item and the items in its bodies each count. An `if`/`else if` chain
            is one item; an `if` or `switch` embedded in another item is not counted again, though its body items
            are. An implicit expression result counts as an item. Macro calls count according to their syntactic
            item kind; macro expansions are not inspected. Nested callable and type bodies are not charged to the
            enclosing body, and each syntactically present callable is checked independently.

            The default warning threshold of 20 is an uncalibrated project proposal, not a prescribed style or a
            claim of equivalence to another linter. A violation occurs only above a configured warning or error
            threshold. Conditional-compilation branches contribute their minimum and maximum possible counts; a
            missing `#else` permits zero. Independent directives are combined without resolving flags or their
            correlations, so an upper bound may be unreachable and can produce a possible violation in only some
            builds or in none. Bodies with syntax errors are skipped. Result builders, test contexts, and generated
            files are not identified automatically; configure thresholds or file exclusions as appropriate. This
            rule does not correct code.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "func f() { let a = 1, b = 2; print(a + b) }".asExample(configuration: Self.smallLimit),
            "func f() { let a = 1\n print(a) }".asExample(configuration: Self.smallLimit),
            "func f() { guard ready else { return } }".asExample(configuration: Self.smallLimit),
            "func f() { if a {} else if b {}; print(1) }".asExample(configuration: Self.smallLimit),
            "func f() { struct Local { func g() { print(1); print(2) } }; print(3) }"
                .asExample(configuration: Self.smallLimit),
            "func f() { func inner() { print(1); print(2) }; print(3) }"
                .asExample(configuration: Self.smallLimit),
            "func f() { let closure = { print(1); print(2) }; print(3) }"
                .asExample(configuration: Self.smallLimit),
            "func f() {\n#if A\nprint(1)\n#else\nprint(2)\n#endif\nprint(3)\n}"
                .asExample(configuration: Self.smallLimit),
            "func f() { print(1); print(2)".asExample(configuration: Self.smallLimit,
                                                         excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "↓func f() { let a = 1; let b = 2; print(a + b) }".asExample(configuration: Self.smallLimit),
            "↓func f() { guard ready else { return }; print(1) }".asExample(configuration: Self.smallLimit),
            "↓func f() { if ready { print(1) } else { print(2) } }"
                .asExample(configuration: Self.smallLimit),
            "↓func f() { switch x { case 0: print(0); default: print(1) } }"
                .asExample(configuration: Self.smallLimit),
            "let closure = ↓{ print(1); print(2); print(3) }".asExample(configuration: Self.smallLimit),
            "var value: Int ↓{ print(1); print(2); return 3 }".asExample(configuration: Self.smallLimit),
            "var value: Int { ↓get { print(1); print(2); return 3 } }"
                .asExample(configuration: Self.smallLimit),
            "↓func f() {\n#if A\nprint(1)\nprint(2)\n#else\nprint(3)\n#endif\nprint(4)\n}"
                .asExample(configuration: Self.smallLimit),
            "↓func f() {\n#if A\nprint(1)\nprint(2)\n#endif\nprint(3)\n}"
                .asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension StatementCountRule {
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
            let bounds = StatementBoundsCounter.count(Syntax(body))
            for parameter in configuration.params where bounds.maximum > parameter.value {
                let count = bounds.minimum == bounds.maximum
                    ? "\(bounds.maximum) statements"
                    : "\(bounds.minimum)...\(bounds.maximum) possible statements"
                violations.append(ReasonedRuleViolation(
                    position: anchor.positionAfterSkippingLeadingTrivia,
                    reason: "Body has \(count); the limit is \(parameter.value)",
                    severity: parameter.severity
                ))
                return
            }
        }
    }

    struct StatementBoundsCounter {
        var minimum = 0
        var maximum = 0

        static func count(_ node: Syntax) -> Self {
            if node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(AccessorBlockSyntax.self) ||
                node.is(ClosureExprSyntax.self) || node.is(StructDeclSyntax.self) ||
                node.is(ClassDeclSyntax.self) || node.is(EnumDeclSyntax.self) || node.is(ActorDeclSyntax.self) {
                return Self()
            }
            if let conditional = node.as(IfConfigDeclSyntax.self) {
                var alternatives = conditional.clauses.map { clause in
                    clause.elements.map { count(Syntax($0)) } ?? Self()
                }
                if !conditional.clauses.contains(where: { $0.poundKeyword.tokenKind == .poundElse }) {
                    alternatives.append(Self())
                }
                return Self(
                    minimum: alternatives.map(\.minimum).min() ?? 0,
                    maximum: alternatives.map(\.maximum).max() ?? 0
                )
            }

            var value = 0
            if let item = node.as(CodeBlockItemSyntax.self) {
                switch item.item {
                case .stmt, .expr:
                    value = 1
                case let .decl(declaration):
                    value = declaration.is(VariableDeclSyntax.self) ? 1 : 0
                @unknown default:
                    value = 0
                }
            }
            var result = Self(minimum: value, maximum: value)
            for child in node.children(viewMode: .sourceAccurate) {
                let bounds = count(child)
                result.minimum += bounds.minimum
                result.maximum += bounds.maximum
            }
            return result
        }
    }
}
