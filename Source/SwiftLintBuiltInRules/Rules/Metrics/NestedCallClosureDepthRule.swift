import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NestedCallClosureDepthRule: Rule {
    var configuration = NestedCallClosureDepthConfiguration()

    private static let smallLimit = ["warning": 1]

    static let description = RuleDescription(
        identifier: "nested_call_closure_depth",
        name: "Nested Call Closure Depth",
        description: "Limit the nesting depth of closures directly passed to function calls",
        rationale: """
            This optional syntax metric counts a closure directly supplied as a function-call argument or trailing
            closure as one level. Nested call-argument closures add levels; sibling closures do not. Local functions,
            initializers, deinitializers, accessors, type declarations, and closures not directly passed to a function
            call start independent scopes. Parenthesized or otherwise wrapped closure expressions, subscript and macro
            arguments are not counted as direct function-call closures.

            The optional `context_boundary_calls` list is empty by default. It contains exact, case-sensitive
            syntactic base names of calls, such as `map` in `values.map` or `map`. A directly passed closure of a
            matching call is not counted and starts a fresh scope; direct call closures inside it are still checked.
            The name matches both unqualified and member calls, regardless of type, overload, or argument labels.
            Other called-expression forms do not match. This project-supplied list does not identify API semantics.

            A closure passed to a call need not be a callback or asynchronous. Synchronous transformations,
            result builders, and test DSLs are included when their syntax matches; the rule does not resolve APIs or
            expand macros. Conditional-compilation branches are inspected as written. Malformed closures are skipped
            and also stop the nesting count of any valid closures inside them. The default warning and error
            thresholds of three and five are configurable project proposals; a finding occurs when the depth exceeds
            a threshold. The rule does not change source code.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "perform { work() }".asExample(configuration: Self.smallLimit),
            "perform({ work() }, completion: { finish() })".asExample(configuration: Self.smallLimit),
            "perform { func nested() { other { work() } }; nested() }".asExample(configuration: Self.smallLimit),
            "let action = { other { work() } }".asExample(configuration: Self.smallLimit),
        ]),
        triggeringExamples: #examples([
            "perform { other ↓{ work() } }".asExample(configuration: Self.smallLimit),
            "perform({ other(↓{ work() }) })".asExample(configuration: Self.smallLimit),
            "perform { work() } completion: { other ↓{ finish() } }".asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension NestedCallClosureDepthRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
            guard !node.hasError, let call = directCall(for: node), !isContextBoundary(call) else {
                return .visitChildren
            }

            let depth = closureDepth(node)
            for parameter in configuration.severityConfiguration.params where depth > parameter.value {
                violations.append(ReasonedRuleViolation(
                    position: node.leftBrace.positionAfterSkippingLeadingTrivia,
                    reason: "Call-argument closure depth is \(depth); the limit is \(parameter.value)",
                    severity: parameter.severity
                ))
                break
            }
            return .visitChildren
        }

        private func closureDepth(_ node: ClosureExprSyntax) -> Int {
            var depth = 1
            var ancestor = node.parent
            while let current = ancestor {
                if let closure = current.as(ClosureExprSyntax.self) {
                    guard !closure.hasError, let call = directCall(for: closure),
                          !isContextBoundary(call) else { break }
                    depth += 1
                } else if startsIndependentScope(current) {
                    break
                }
                ancestor = current.parent
            }
            return depth
        }

        private func directCall(for node: ClosureExprSyntax) -> FunctionCallExprSyntax? {
            guard let parent = node.parent else { return nil }
            if let call = parent.as(FunctionCallExprSyntax.self), call.trailingClosure?.id == node.id {
                return call
            }
            if let argument = parent.as(LabeledExprSyntax.self) {
                return argument.parent?.as(LabeledExprListSyntax.self)?.parent?.as(FunctionCallExprSyntax.self)
            }
            if let trailing = parent.as(MultipleTrailingClosureElementSyntax.self) {
                return trailing.parent?.parent?.as(FunctionCallExprSyntax.self)
            }
            return nil
        }

        private func isContextBoundary(_ call: FunctionCallExprSyntax) -> Bool {
            let expression = call.calledExpression
            let name = expression.as(DeclReferenceExprSyntax.self)?.baseName.text ??
                expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text
            return name.map(configuration.contextBoundaryCalls.contains) ?? false
        }

        private func startsIndependentScope(_ node: Syntax) -> Bool {
            node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(AccessorBlockSyntax.self) ||
                node.is(ActorDeclSyntax.self) || node.is(ClassDeclSyntax.self) ||
                node.is(EnumDeclSyntax.self) || node.is(StructDeclSyntax.self) ||
                node.is(ExtensionDeclSyntax.self) || node.is(ProtocolDeclSyntax.self)
        }
    }
}

struct NestedCallClosureDepthConfiguration: RuleConfiguration {
    typealias Parent = NestedCallClosureDepthRule

    @ConfigurationElement(inline: true)
    private(set) var severityConfiguration = SeverityLevelsConfiguration<Parent>(warning: 3, error: 5)
    @ConfigurationElement(key: "context_boundary_calls")
    private(set) var contextBoundaryCalls = [String]()

    mutating func apply(configuration: Any) throws(Issue) {
        // Delegate first to preserve the original array, dictionary, and error behavior.
        try severityConfiguration.apply(configuration: configuration)
        guard let dictionary = configuration as? [String: Any?],
              let value = dictionary[$contextBoundaryCalls.key] else { return }
        guard let value else { throw .invalidConfiguration(ruleID: Parent.identifier) }
        try contextBoundaryCalls.apply(value, ruleID: Parent.identifier)
    }
}
