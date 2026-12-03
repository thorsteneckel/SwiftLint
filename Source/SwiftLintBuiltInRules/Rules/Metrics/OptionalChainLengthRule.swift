import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OptionalChainLengthRule: Rule {
    var configuration = SeverityLevelsConfiguration<Self>(warning: 3)

    private static let smallLimit = ["warning": 2]

    static let description = RuleDescription(
        identifier: "optional_chain_length",
        name: "Optional Chain Length",
        description: "Limit the number of explicit optional steps in an access chain",
        rationale: """
            This optional metric counts written optional-chaining `?` operations connected along a member,
            function-call, or subscript receiver. Ordinary nonoptional accesses do not increase the count.
            Each chain is reported once, at its first optional operation. Parenthesized groups, force unwraps,
            operators, arguments, and closure bodies form boundaries; chains inside arguments and closures are
            measured separately. Optional type markers, `try?`, and conditional casts are not counted.

            A chain is skipped if its analyzed syntax contains an error or if it is inside a macro, an attributed
            declaration, or a closure with an attributed signature. Macro expansion and type information are not
            resolved; all syntactic compilation branches are visited. The default warning threshold of three is an
            uncalibrated project proposal, not a Swift recommendation or complete equivalence to another linter.
            A violation occurs only above a configured warning or error threshold. No correction is offered.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "let x = root?.a?.b",
            "let x = root?.a.b.c",
            "let x = (root?.a)?.b",
            "let x = root?.a!.b?.c",
            "let x = root?.find(other?.a?.b)",
            "let x = try? root?.a?.b",
            "let x: String? = nil",
            "let x = #example(root?.a?.b?.c)",
            "@Example var x = root?.a?.b?.c",
            "let x = root?.a?.b".asExample(configuration: Self.smallLimit),
        ]),
        triggeringExamples: #examples([
            "let x = root↓?.a?.b?.c?.d",
            "let x = root↓?.a?.b?.c".asExample(configuration: Self.smallLimit),
            "let x = root↓?()?.child?[0]?.name".asExample(configuration: Self.smallLimit),
            "let x = root↓?.find(other↓?.a?.b?.c)?.next?.value"
                .asExample(configuration: Self.smallLimit),
        ])
    )
}

private extension OptionalChainLengthRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var visited = Set<SyntaxIdentifier>()

        override func visitPost(_ node: OptionalChainingExprSyntax) {
            guard visited.insert(node.id).inserted, !node.hasError, node.questionMark.presence == .present,
                  !isInExcludedContext(node) else { return }
            guard let count = chainLength(startingAt: node) else { return }
            for parameter in configuration.params where count > parameter.value {
                violations.append(ReasonedRuleViolation(
                    position: node.questionMark.positionAfterSkippingLeadingTrivia,
                    reason: "Optional chain has \(count) explicit optional steps; the limit is \(parameter.value)",
                    severity: parameter.severity
                ))
                return
            }
        }

        private func chainLength(startingAt node: OptionalChainingExprSyntax) -> Int? {
            var current = Syntax(node)
            var count = 1
            while let parent = current.parent {
                if let optional = parent.as(OptionalChainingExprSyntax.self), optional.expression.id == current.id {
                    visited.insert(optional.id)
                    guard !optional.hasError, optional.questionMark.presence == .present else { return nil }
                    count += 1
                    current = parent
                } else if let member = parent.as(MemberAccessExprSyntax.self), member.base?.id == current.id {
                    guard !member.hasError else { return nil }
                    current = parent
                } else if let call = parent.as(FunctionCallExprSyntax.self), call.calledExpression.id == current.id {
                    guard !call.hasError else { return nil }
                    current = parent
                } else if let call = parent.as(SubscriptCallExprSyntax.self), call.calledExpression.id == current.id {
                    guard !call.hasError else { return nil }
                    current = parent
                } else {
                    break
                }
            }
            return count
        }

        private func isInExcludedContext(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(MacroExpansionExprSyntax.self) || current.is(MacroExpansionDeclSyntax.self) ||
                    current.is(AttributeSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                if let closure = current.as(ClosureExprSyntax.self),
                   let signature = closure.signature, !signature.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
