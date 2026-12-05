import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct BinaryOperatorParameterNamesRule: Rule {
    var configuration = BinaryOperatorParameterNamesConfiguration()

    static let description = RuleDescription(
        identifier: "binary_operator_parameter_names",
        name: "Binary Operator Parameter Names",
        description: "Review the local names of binary operator parameters",
        rationale: """
            A project may choose `lhs` and `rhs` as conventional names for the left and right parameters of
            binary operators. This optional advisory checks function definitions with an operator name and
            exactly two parameters, including free and static operators. It checks local parameter names, not
            labels, and permits an unused parameter named `_`. Protocol requirements, attributed declarations
            and closure signatures, macro contexts, malformed declarations, unary operators and functions without
            bodies are skipped.

            Domain-specific names may better explain asymmetric operands. Use `excluded_operators` for operators
            that need other names. The rule does not resolve conformances or references and offers no automatic
            renaming. Ruby's single `other` operand is not a direct Swift equivalent.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func + (lhs: A, rhs: A) -> A { lhs }",
            "func + (_ lhs: A, _ rhs: A) -> A { lhs }",
            "func + (_: A, rhs: A) -> A { rhs }",
            "func + (left: A, right: A) -> A { left }".asExample(configuration: ["excluded_operators": ["+"]]),
            "prefix func ! (value: A) -> A { value }",
            "func add(left: A, right: A) -> A { left }",
            "protocol P { static func + (left: Self, right: Self) -> Self }",
            "@Example func + (left: A, right: A) -> A { left }",
        ]),
        triggeringExamples: #examples([
            "func + (↓left: A, ↓right: A) -> A { left }",
            "func + (lhs: A, ↓right: A) -> A { lhs }",
            "struct A { static func == (_ ↓first: A, _ ↓second: A) -> Bool { true } }",
            "func <+> (↓first: A, rhs: B) -> A { first }",
        ])
    )
}

private extension BinaryOperatorParameterNamesRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionDeclSyntax) {
            guard !node.hasError, node.body != nil, case .binaryOperator = node.name.tokenKind,
                  !configuration.excludedOperators.contains(node.name.text), !hasExcludedContext(node) else { return }
            let parameters = Array(node.signature.parameterClause.parameters)
            guard parameters.count == 2 else { return }
            for (parameter, expected) in zip(parameters, ["lhs", "rhs"]) {
                let name = parameter.secondName ?? parameter.firstName
                guard name.presence == .present, case .identifier = name.tokenKind else { continue }
                let raw = name.text
                let spelling = raw.hasPrefix("`") && raw.hasSuffix("`") ? String(raw.dropFirst().dropLast()) : raw
                if spelling != expected {
                    violations.append(name.positionAfterSkippingLeadingTrivia)
                }
            }
        }

        private func hasExcludedContext(_ node: FunctionDeclSyntax) -> Bool {
            if !node.attributes.isEmpty {
                return true
            }
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(ProtocolDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) {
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
