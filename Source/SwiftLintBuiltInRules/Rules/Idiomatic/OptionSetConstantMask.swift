import Foundation
import SwiftLintCore
import SwiftSyntax

struct OptionSetConstantMask {
    enum Width { case single, multiple }

    let literal: Int
    let shift: TokenSyntax?

    init?(_ value: ExprSyntax?) {
        guard let call = value?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "Self",
              let argument = call.arguments.onlyElement, argument.label?.text == "rawValue" else { return nil }
        if let integer = argument.expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue, integer > 0 {
            literal = integer
            shift = nil
        } else if let expression = argument.expression.as(InfixOperatorExprSyntax.self),
                  expression.leftOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue == 1,
                  let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "<<",
                  let count = expression.rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
            literal = count
            shift = token
        } else {
            return nil
        }
    }

    func bits(integer: String, path: URL, arguments: [String]) -> Width? {
        guard let shift else { return literal.nonzeroBitCount == 1 ? .single : .multiple }
        // The narrowest targets supported by Swift have 32-bit Int and UInt.
        let width = Int(integer.filter(\.isNumber)) ?? 32
        guard literal < width, shift.refersToStandardLibrarySymbol(
            named: "<<(_:_:)", in: path, compilerArguments: arguments
        ) else { return nil }
        return .single
    }
}
