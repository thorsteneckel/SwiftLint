import SwiftLintCore

@SwiftSyntaxRule
struct EmptyParametersRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "empty_parameters",
        name: "Empty Parameters",
        description: "Paused: changing a Void parameter to no parameters can change function arity",
        rationale: """
            This rule is temporarily paused and emits no violations or corrections. A function type written as
            `(Void) -> Result` can accept one empty-tuple argument, while `() -> Result` has no arguments. Rewriting
            one to the other can change an API and break its callers; a locally defined `Void` can also mean a
            different type. Syntax alone does not establish that the conversion is safe.

            The rule identifier and severity configuration remain available for existing configurations. Since the
            rule emits no violations, `superfluous_disable_command` may report its disable commands as unnecessary.
            This pause does not change how other rules traverse enabled and disabled regions.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let callback: (Void) -> Int = { _ in 7 }; let result = callback(())",
            "typealias Callback = (Void) -> Void",
            "let callback: () -> Void = {}",
        ])
    )
}

private extension EmptyParametersRule {
    // Kept as a registered rule so existing configurations retain their identifier and severity setting.
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {}
}
