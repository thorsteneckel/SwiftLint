import SwiftBasicFormat
import SwiftSyntax

@SwiftSyntaxRule(explicitRewriter: true, optIn: true)
struct ReturnValueFromVoidFunctionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "return_value_from_void_function",
        name: "Return Value from Void Function",
        description: "Returning values from Void functions should be avoided",
        kind: .idiomatic,
        minSwiftVersion: .fiveDotOne,
        nonTriggeringExamples: ReturnValueFromVoidFunctionRuleExamples.nonTriggeringExamples,
        triggeringExamples: ReturnValueFromVoidFunctionRuleExamples.triggeringExamples
    )
}

private extension ReturnValueFromVoidFunctionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ReturnStmtSyntax) {
            if node.expression != nil,
               let functionNode = Syntax(node).enclosingFunction(),
               functionNode.returnsVoid {
                violations.append(node.positionAfterSkippingLeadingTrivia)
            }
        }
    }

    final class Rewriter: ViolationsSyntaxRewriter<ConfigurationType> {
        override func visitAny(_ node: Syntax) -> Syntax? {
            // Enabled returns may occur inside a node that starts in a disabled region.
            // Each return is checked against its original position before rewriting.
            nil
        }

        override func visit(_ statements: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax {
            let originalReturn = statements.last?.item.as(ReturnStmtSyntax.self)
            let isEnabled = originalReturn.map { !isDisabled(atStartPositionOf: $0) } ?? false
            let returnsVoid = Syntax(statements).enclosingFunction()?.returnsVoid == true
            let visitedStatements = super.visit(statements)
            guard isEnabled, returnsVoid,
                  let returnStmt = visitedStatements.last?.item.as(ReturnStmtSyntax.self),
                  let expr = returnStmt.expression else {
                return visitedStatements
            }
            numberOfCorrections += 1
            let newStmtList = Array(visitedStatements.dropLast()) + [
                CodeBlockItemSyntax(item: .expr(expr))
                    .with(\.leadingTrivia, returnStmt.leadingTrivia),
                CodeBlockItemSyntax(item: .stmt(StmtSyntax(
                    returnStmt
                        .with(\.expression, nil)
                        .with(
                            \.leadingTrivia,
                            .newline + (returnStmt.leadingTrivia.indentation(isOnNewline: false) ?? []))
                        .with(\.trailingTrivia, returnStmt.trailingTrivia)
                ))),
            ]
            return CodeBlockItemListSyntax(newStmtList)
        }
    }
}

private extension Syntax {
    func enclosingFunction() -> FunctionDeclSyntax? {
        if let node = `as`(FunctionDeclSyntax.self) {
            return node
        }

        if `is`(ClosureExprSyntax.self) || `is`(VariableDeclSyntax.self) || `is`(InitializerDeclSyntax.self) {
            return nil
        }

        return parent?.enclosingFunction()
    }
}

private extension FunctionDeclSyntax {
    var returnsVoid: Bool {
        guard let type = signature.returnClause?.type else {
            return true
        }
        return type.as(IdentifierTypeSyntax.self)?.name.text == "Void"
            || type.as(TupleTypeSyntax.self)?.elements.isEmpty == true
    }
}
