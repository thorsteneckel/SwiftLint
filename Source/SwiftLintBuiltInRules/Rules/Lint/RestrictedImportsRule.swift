import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RestrictedImportsRule: Rule {
    var configuration = RestrictedImportsConfiguration()

    static let description = RuleDescription(
        identifier: "restricted_imports",
        name: "Restricted Imports",
        description: "Avoid importing configured modules and qualified import paths",
        rationale: """
            Configure `restricted_modules` with module paths to restrict them and their descendants, and
            `restricted_imports` with exact qualified import paths. `allowed_imports` exempts an exact path;
            `allow_testable_imports` can exempt imports marked `@testable`. These lists are empty by default.
            Use separate SwiftLint configurations for targets, test support, and explicitly permitted adapters.
            This syntax rule checks import declarations only; it cannot detect individual API use through a
            module-wide import, resolve module aliases, or infer the active target and build settings.

            By default all conditional-compilation branches are checked. Configure `true_conditions` and
            `false_conditions` with individual predicates such as `DEBUG` or `canImport(XCTest)` for a build
            variant. Entries describe atoms, not whole compound expressions.
            The rule evaluates `!`, `&&`, `||`, parentheses, and the ordering of `#if`/`#elseif`/`#else` branches.
            Unknown or conflicting conditions remain potentially active, so other variants can still be reported.
            Syntax errors are skipped. The rule does not provide automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation",
            "import Forbidden".asExample(configuration: ["restricted_modules": ["Other"]]),
            "import ForbiddenExtra".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "import Forbidden.Adapter".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "allowed_imports": ["Forbidden.Adapter"],
            ]),
            "import Forbidden".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "allowed_imports": ["Forbidden"],
            ]),
            "import struct Forbidden.`Type`".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "allowed_imports": ["Forbidden.Type"],
            ]),
            "@testable import Forbidden".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "allow_testable_imports": true,
            ]),
            "import struct Forbidden.Safe".asExample(configuration: ["restricted_imports": ["Forbidden.Unsafe"]]),
            "import `class`".asExample(configuration: ["restricted_modules": ["Other"]]),
            "#if DEBUG\nimport Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "false_conditions": ["DEBUG"],
            ]),
            "#if canImport(Forbidden)\nimport Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "false_conditions": ["canImport(Forbidden)"],
            ]),
            "#if DEBUG\nimport Other\n#else\nimport Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "true_conditions": ["DEBUG"],
            ]),
            "#if A\nimport Other\n#elseif B\nimport Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "true_conditions": ["A", "B"],
            ]),
            "#if A && (B || !C)\nimport Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "true_conditions": ["A", "C"],
                "false_conditions": ["B"],
            ]),
            "import".asExample(configuration: ["restricted_modules": ["Forbidden"]], excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "↓import Forbidden".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "↓import Forbidden.Adapter".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "↓import struct Forbidden.Value".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "↓import struct Forbidden.Value".asExample(configuration: ["restricted_imports": ["Forbidden.Value"]]),
            "↓import `class`".asExample(configuration: ["restricted_modules": ["class"]]),
            "↓import struct Forbidden.`Type`".asExample(configuration: ["restricted_imports": ["Forbidden.Type"]]),
            "@testable ↓import Forbidden".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "public ↓import Forbidden".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "#if canImport(Forbidden)\n↓import Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "true_conditions": ["canImport(Forbidden)"],
            ]),
            "#if DEBUG\n↓import Forbidden\n#endif".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
            "#if DEBUG\nimport Other\n#else\n↓import Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "false_conditions": ["DEBUG"],
            ]),
            "#if A\nimport Other\n#elseif B\n↓import Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "false_conditions": ["A"],
                "true_conditions": ["B"],
            ]),
            "#if DEBUG\n↓import Forbidden\n#endif".asExample(configuration: [
                "restricted_modules": ["Forbidden"],
                "true_conditions": ["DEBUG"],
                "false_conditions": ["DEBUG"],
            ]),
            "let emoji = \"😀\"\n↓import Forbidden".asExample(configuration: ["restricted_modules": ["Forbidden"]]),
        ])
    )
}

private extension RestrictedImportsRule {
    enum Truth {
        case satisfied
        case unsatisfied
        case unknown

        var negated: Self {
            switch self {
            case .satisfied: .unsatisfied
            case .unsatisfied: .satisfied
            case .unknown: .unknown
            }
        }

        func conjunction(_ other: Self) -> Self {
            if self == .unsatisfied || other == .unsatisfied {
                return .unsatisfied
            }
            return self == .satisfied && other == .satisfied ? .satisfied : .unknown
        }

        func disjunction(_ other: Self) -> Self {
            if self == .satisfied || other == .satisfied {
                return .satisfied
            }
            return self == .unsatisfied && other == .unsatisfied ? .unsatisfied : .unknown
        }
    }

    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ImportDeclSyntax) {
            guard !node.hasError, node.importKeyword.presence == .present,
                  isPotentiallyActive(node), !isAllowedTestable(node) else { return }
            let path = normalizedPath(node.path.map(\.name.text).joined(separator: "."))
            guard !configuration.allowedImports.contains(where: { normalizedPath($0) == path }) else { return }
            let restrictedModule = configuration.restrictedModules.contains { module in
                let module = normalizedPath(module)
                return !module.isEmpty && (path == module || path.hasPrefix(module + "."))
            }
            let restrictedImport = configuration.restrictedImports.contains { normalizedPath($0) == path }
            guard restrictedModule || restrictedImport else { return }
            violations.append(ReasonedRuleViolation(
                position: node.importKeyword.positionAfterSkippingLeadingTrivia,
                reason: "Import '\(path)' is restricted"
            ))
        }

        private func normalizedPath(_ path: String) -> String {
            path.split(separator: ".", omittingEmptySubsequences: false).map { component in
                if component.first == "`", component.last == "`", component.count >= 2 {
                    return String(component.dropFirst().dropLast())
                }
                return String(component)
            }.joined(separator: ".")
        }

        private func isAllowedTestable(_ node: ImportDeclSyntax) -> Bool {
            configuration.allowTestableImports && node.attributes.contains { attribute in
                attribute.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "testable"
            }
        }

        private func isPotentiallyActive(_ node: ImportDeclSyntax) -> Bool {
            var ancestor = Syntax(node).parent
            while let current = ancestor {
                if let clause = current.as(IfConfigClauseSyntax.self), branchTruth(clause) == .unsatisfied {
                    return false
                }
                ancestor = current.parent
            }
            return true
        }

        private func branchTruth(_ target: IfConfigClauseSyntax) -> Truth {
            guard let conditional = target.parent?.parent?.as(IfConfigDeclSyntax.self) else { return .unknown }
            var remaining: Truth = .satisfied
            for clause in conditional.clauses {
                let condition = clause.condition.map { evaluate($0) } ?? .satisfied
                if clause.id == target.id {
                    return remaining.conjunction(condition)
                }
                remaining = remaining.conjunction(condition.negated)
            }
            return .unknown
        }

        private func evaluate(_ expression: ExprSyntax, depth: Int = 0) -> Truth {
            guard depth < 128 else { return .unknown }
            if let literal = expression.as(BooleanLiteralExprSyntax.self) {
                return literal.literal.text == "true" ? .satisfied : .unsatisfied
            }
            if let prefix = expression.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!" {
                return evaluate(prefix.expression, depth: depth + 1).negated
            }
            if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
               let element = tuple.elements.first, element.label == nil, element.trailingComma == nil {
                return evaluate(element.expression, depth: depth + 1)
            }
            guard let sequence = expression.as(SequenceExprSyntax.self) else { return configuredTruth(expression) }
            return evaluateSequence(sequence, depth: depth + 1)
        }

        private func evaluateSequence(_ sequence: SequenceExprSyntax, depth: Int) -> Truth {
            let elements = Array(sequence.elements)
            guard !elements.isEmpty, elements.count % 2 == 1 else { return configuredTruth(ExprSyntax(sequence)) }
            var disjunction: Truth = .unsatisfied
            var conjunction = evaluate(elements[0], depth: depth)
            for index in stride(from: 1, to: elements.count, by: 2) {
                guard let operation = elements[index].as(BinaryOperatorExprSyntax.self) else {
                    return configuredTruth(ExprSyntax(sequence))
                }
                let next = evaluate(elements[index + 1], depth: depth)
                switch operation.operator.text {
                case "&&": conjunction = conjunction.conjunction(next)
                case "||":
                    disjunction = disjunction.disjunction(conjunction)
                    conjunction = next
                default: return configuredTruth(ExprSyntax(sequence))
                }
            }
            return disjunction.disjunction(conjunction)
        }

        private func configuredTruth(_ expression: ExprSyntax) -> Truth {
            let text = expression.tokens(viewMode: .sourceAccurate).map(\.text).joined()
            let isTrue = configuration.trueConditions.contains { $0.filter { !$0.isWhitespace } == text }
            let isFalse = configuration.falseConditions.contains { $0.filter { !$0.isWhitespace } == text }
            guard isTrue != isFalse else { return .unknown }
            return isTrue ? .satisfied : .unsatisfied
        }
    }
}
