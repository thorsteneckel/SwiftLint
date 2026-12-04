import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DoCatchStatementCountRule: Rule {
    var configuration = DoCatchStatementCountConfiguration()

    static let description = RuleDescription(
        identifier: "do_catch_statement_count",
        name: "Do-Catch Statement Count",
        description: "Limit the number of statements protected by a single do-catch",
        rationale: """
            Count immediate body items, including initialized local bindings. A nested block is one item,
            and each nested do-catch receives its own measurement. Local function and type declarations
            do not contribute. Conditional compilation contributes the minimum of the alternatives.
            Enable `only_throwing` to count items with a written `throw` or propagating `try` outside
            nested functions, closures and do-catches. Catch bodies are outside the measured body.
            """,
        kind: .metrics,
        nonTriggeringExamples: #examples([
            "do { try load() } catch { log(error); recover() }".asExample(configuration: ["warning": 1]),
            "do { prepare(); finish() }".asExample(configuration: ["warning": 1]),
        ]),
        triggeringExamples: #examples([
            "↓do { prepare(); try load() } catch { recover() }".asExample(configuration: ["warning": 1]),
        ])
    )
}

private extension DoCatchStatementCountRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: DoStmtSyntax) {
            guard !node.catchClauses.isEmpty, !node.hasError else { return }
            let count = itemCount(node.body.statements)
            guard let limit = configuration.severityConfiguration.params.first(where: { count > $0.value }) else {
                return
            }
            violations.append(.init(
                position: node.doKeyword.positionAfterSkippingLeadingTrivia,
                reason: "Do-catch protects at least \(count) statements (limit \(limit.value))",
                severity: limit.severity
            ))
        }

        private func itemCount(_ items: CodeBlockItemListSyntax) -> Int {
            items.reduce(into: 0) { count, item in
                if let conditional = item.item.as(IfConfigDeclSyntax.self) {
                    if conditional.clauses.last?.poundKeyword.tokenKind == .poundElse {
                        count += conditional.clauses.map { clause in
                            if case let .statements(items) = clause.elements {
                                return itemCount(items)
                            }
                            return 0
                        }.min() ?? 0
                    }
                } else if item.item.is(VariableDeclSyntax.self) || !item.item.is(DeclSyntax.self) {
                    if !configuration.onlyThrowing || ThrowingSyntax.containsOperation(in: item) {
                        count += 1
                    }
                }
            }
        }
    }
}

private enum ThrowingSyntax {
    static func containsOperation(in node: some SyntaxProtocol) -> Bool {
        if let attempt = node.as(TryExprSyntax.self) {
            return attempt.questionOrExclamationMark == nil
        }
        if node.is(ThrowStmtSyntax.self) {
            return true
        }
        if node.is(ClosureExprSyntax.self) || node.is(FunctionDeclSyntax.self) ||
            node.is(AccessorBlockSyntax.self) || node.isProtocol((any DeclGroupSyntax).self) {
            return false
        }
        if let statement = node.as(DoStmtSyntax.self), !statement.catchClauses.isEmpty {
            return false
        }
        return node.children(viewMode: .sourceAccurate).contains { containsOperation(in: $0) }
    }
}
