import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct LocalBindingCountRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 10, error: 15)

    private static let smallLimit = ["warning": 1]

    static let description = RuleDescription(
        identifier: "local_binding_count",
        name: "Local Binding Count",
        description: "Limit the number of explicitly declared local binding names in a function",
        rationale: """
            This optional syntax metric counts explicitly written local `let` and `var` names in function bodies,
            including nested tuple patterns and separate bindings in one declaration. Wildcards do not count.
            Each declaration counts even when a name shadows another. Nested function, closure, accessor, and
            local type bodies are independent and are not charged to the enclosing function; nested functions
            are checked separately. Parameters, conditional bindings, loop, switch and catch patterns are not
            counted. Initializers, accessors and closures are not checked as independent targets in this subset.

            A function containing syntax errors anywhere in its declaration, including nested scopes, is skipped.
            Unsupported declaration patterns in its counted scope also cause a skip. For conditional-compilation
            blocks, only names written outside those blocks count; a finding reports this count as a lower bound.
            This can miss a violation when conditional branches add names, but does not add mutually exclusive
            branches together. Nested callable and type scopes are excluded from those latter checks. Macro calls
            and their arguments are not inspected or expanded, and functions inside macro arguments are not checked.
            This syntax metric does not measure
            variable lifetime, data flow, or generated bindings. Use SwiftLint file exclusions for generated code.
            The default warning and error thresholds of ten and fifteen are uncalibrated project proposals, not
            language requirements. A finding occurs only when the count exceeds a configured threshold. No
            automatic correction is provided.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "func f(parameter: Int) { let value = parameter }".asExample(configuration: Self.smallLimit),
            "func f() { let (_, value) = pair }".asExample(configuration: Self.smallLimit),
            "func f() { if let value = value { print(value) } }".asExample(configuration: Self.smallLimit),
            "func f() { func inner() { let x = 1 }; let outer = 1 }"
                .asExample(configuration: Self.smallLimit),
            "func f() { let work = { let a = 1; let b = 2 }; work() }"
                .asExample(configuration: Self.smallLimit),
            "func f() {\n#if DEBUG\nlet a = 1\n#else\nlet b = 2\n#endif\nlet c = 3\n}"
                .asExample(configuration: Self.smallLimit),
        ]),
        triggeringExamples: #examples([
            "↓func f() { let a = 1; let b = 2 }".asExample(configuration: Self.smallLimit),
            "↓func f() { let (a, (b, _)) = values }".asExample(configuration: Self.smallLimit),
            "↓func f() { let a = 1, b = 2 }".asExample(configuration: Self.smallLimit),
            "↓func f() { if ready { let a = 1; let b = 2 } }".asExample(configuration: Self.smallLimit),
            "↓func f() {\nlet a = 1; let b = 2\n#if DEBUG\nlet c = 3\n#endif\n}"
                .asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension LocalBindingCountRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, !isInsideMacro(node), let body = node.body,
                  let count = Counter.count(Syntax(body)) else { return }
            for parameter in configuration.params where count.minimum > parameter.value {
                let quantity = count.isLowerBound ? "at least \(count.minimum)" : "\(count.minimum)"
                violations.append(ReasonedRuleViolation(
                    position: node.funcKeyword.positionAfterSkippingLeadingTrivia,
                    reason: "Function has \(quantity) local binding names; the limit is \(parameter.value)",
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

    struct Count {
        var minimum = 0
        var isLowerBound = false
    }

    enum Counter {
        static func count(_ node: Syntax) -> Count? {
            if isIndependentScope(node) || node.is(MacroExpansionExprSyntax.self) ||
                node.is(MacroExpansionDeclSyntax.self) {
                return Count()
            }
            if node.is(IfConfigDeclSyntax.self) {
                return Count(isLowerBound: true)
            }
            var total = Count()
            if let item = node.as(CodeBlockItemSyntax.self),
               let declaration = item.item.as(VariableDeclSyntax.self) {
                for binding in declaration.bindings {
                    guard let names = names(in: binding.pattern) else { return nil }
                    total.minimum += names
                }
            }
            for child in node.children(viewMode: .sourceAccurate) {
                guard let childCount = count(child) else { return nil }
                total.minimum += childCount.minimum
                total.isLowerBound = total.isLowerBound || childCount.isLowerBound
            }
            return total
        }

        private static func isIndependentScope(_ node: Syntax) -> Bool {
            node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(AccessorBlockSyntax.self) ||
                node.is(ClosureExprSyntax.self) || node.is(StructDeclSyntax.self) ||
                node.is(ClassDeclSyntax.self) || node.is(EnumDeclSyntax.self) || node.is(ActorDeclSyntax.self) ||
                node.is(ProtocolDeclSyntax.self) || node.is(ExtensionDeclSyntax.self)
        }

        private static func names(in pattern: PatternSyntax) -> Int? {
            if let identifier = pattern.as(IdentifierPatternSyntax.self) {
                guard identifier.identifier.presence == .present else { return nil }
                return identifier.identifier.text == "_" ? 0 : 1
            }
            if pattern.is(WildcardPatternSyntax.self) {
                return 0
            }
            if let tuple = pattern.as(TuplePatternSyntax.self) {
                var total = 0
                for element in tuple.elements {
                    guard let names = names(in: element.pattern) else { return nil }
                    total += names
                }
                return total
            }
            return nil
        }
    }
}
