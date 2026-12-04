import SwiftLintCore
import SwiftSyntax

/// Straight-line statements that can contribute to one system Net-SNMP session.
enum NetSNMPSessionOperation {
    case variable(TokenSyntax, constructor: TokenSyntax)
    case call(TokenSyntax, session: TokenSyntax)
    case field(TokenSyntax, property: TokenSyntax, value: ExprSyntax)
    case other

    init(_ item: CodeBlockItemSyntax) {
        if let decl = item.item.as(VariableDeclSyntax.self), let binding = decl.bindings.onlyElement,
           let value = binding.initializer?.value.as(FunctionCallExprSyntax.self) {
            if decl.bindingSpecifier.tokenKind == .keyword(.var),
               let name = binding.pattern.as(IdentifierPatternSyntax.self),
               value.arguments.isEmpty, let token = Self.reference(value.calledExpression),
               ["snmp_session", "netsnmp_session"].contains(token.text) {
                self = .variable(name.identifier, constructor: token)
            } else {
                self = Self.call(value)
            }
            return
        }
        let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression
        if let assignment = expression?.as(InfixOperatorExprSyntax.self),
           assignment.operator.is(AssignmentExprSyntax.self) {
            if let member = assignment.leftOperand.as(MemberAccessExprSyntax.self),
               let base = member.base?.as(DeclReferenceExprSyntax.self)?.baseName {
                self = .field(base, property: member.declName.baseName, value: assignment.rightOperand)
            } else if assignment.leftOperand.is(DiscardAssignmentExprSyntax.self),
                      let call = assignment.rightOperand.as(FunctionCallExprSyntax.self) {
                self = Self.call(call)
            } else {
                self = .other
            }
        } else if let call = expression?.as(FunctionCallExprSyntax.self) {
            self = Self.call(call)
        } else {
            self = .other
        }
    }

    private static func call(_ call: FunctionCallExprSyntax) -> Self {
        guard call.trailingClosure == nil, let token = reference(call.calledExpression),
              ["snmp_open", "snmp_sess_open", "snmp_sess_init"].contains(token.text),
              let argument = call.arguments.onlyElement, argument.label == nil,
              let base = argument.expression.as(InOutExprSyntax.self)?.expression.as(DeclReferenceExprSyntax.self)
        else { return .other }
        return .call(token, session: base.baseName)
    }

    var opensSession: Bool {
        guard case let .call(token, _) = self else { return false }
        return token.text != "snmp_sess_init"
    }

    static func reference(_ expression: ExprSyntax) -> TokenSyntax? {
        if let simple = expression.as(DeclReferenceExprSyntax.self) { return simple.baseName }
        guard let member = expression.as(MemberAccessExprSyntax.self),
              member.base?.is(DeclReferenceExprSyntax.self) == true else { return nil }
        return member.declName.baseName
    }
}
