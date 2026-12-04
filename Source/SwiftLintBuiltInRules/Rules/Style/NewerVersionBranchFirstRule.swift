import SwiftIfConfig
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NewerVersionBranchFirstRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "newer_version_branch_first",
        name: "Newer Version Branch First",
        description: "Put the newer version first in a two-branch conditional compilation block",
        rationale: """
            Put the implementation for the current toolchain or language mode before its compatibility fallback.
            Keep the same version predicate when rearranging the branches. The swift predicate checks the selected
            language mode. The compiler predicate checks the toolchain version. The rule considers a single version
            comparison with two nonempty branches.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "#if swift(>=6.0)\nmodern()\n#else\nlegacy()\n#endif",
            "#if compiler(<6.0)\n#error(\"A newer compiler is required\")\n#endif",
            "#if swift(<6.0) && os(iOS)\nlegacy()\n#else\nmodern()\n#endif",
            "#if compiler(<5.9)\nold()\n#elseif compiler(<6.0)\nmid()\n#else\nnew()\n#endif",
            "#if compiler(<5.9)\n// Intentionally empty\n#else\nmodern()\n#endif",
        ]),
        triggeringExamples: #examples([
            "#if ↓swift(<6.0)\nlegacy()\n#else\nmodern()\n#endif",
            "#if ↓compiler(<5.10.1)\nlegacy()\n#else\nmodern()\n#endif",
            "#if ↓!compiler(>=6)\nlegacy()\n#else\nmodern()\n#endif",
        ])
    )
}

private extension NewerVersionBranchFirstRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: IfConfigDeclSyntax) {
            guard node.clauses.count == 2, node.clauses.last?.poundKeyword.tokenKind == .poundElse,
                  node.clauses.allSatisfy({ $0.elements?.firstToken(viewMode: .sourceAccurate) != nil }),
                  let condition = node.clauses.first?.condition, condition.selectsOlderVersions else { return }
            violations.append(condition.positionAfterSkippingLeadingTrivia)
        }
    }
}

private extension ExprSyntax {
    var selectsOlderVersions: Bool {
        let condition = removingParentheses
        let negation = condition.as(PrefixOperatorExprSyntax.self)
        guard negation == nil || negation?.operator.text == "!",
              let call = (negation?.expression ?? condition).removingParentheses.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
              ["swift", "compiler"].contains(name), let argument = call.arguments.onlyElement, argument.label == nil,
              let comparison = argument.expression.as(PrefixOperatorExprSyntax.self),
              comparison.operator.text == (negation == nil ? "<" : ">="),
              let version = VersionTuple(parsing: comparison.expression.trimmedDescription),
              version.components.count <= 5, version.components.allSatisfy({ $0 >= 0 }) else { return false }
        return true
    }

    var removingParentheses: ExprSyntax {
        guard let element = `as`(TupleExprSyntax.self)?.elements.onlyElement,
              element.label == nil, element.trailingComma == nil else { return self }
        return element.expression.removingParentheses
    }
}
