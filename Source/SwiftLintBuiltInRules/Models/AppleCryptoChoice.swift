import SwiftLintCore
import SwiftSyntax

/// Resolves constant SDK choices through immutable bindings and exact standard integer conversions.
struct AppleCryptoChoice {
    let symbols: AppleCryptoSymbols
    let constants: FileLocalConstants
    let types: SourceKitExpressionTypes

    func identifier(_ expression: ExprSyntax) -> String? {
        guard let value = underlying(expression),
              value.is(DeclReferenceExprSyntax.self) || value.is(MemberAccessExprSyntax.self) else { return nil }
        return symbols.identifier(of: value)
    }

    func underlying(_ expression: ExprSyntax) -> ExprSyntax? {
        var current = expression
        var seen = Set<Int>()
        while true {
            if let call = current.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
               argument.label == nil, types[call] == "Swift.UInt32",
               symbols.identifier(of: call.calledExpression, selectingConstructor: true) ==
                   "s:SUss17FixedWidthIntegerRzrlEyxqd__cSzRd__lufc" {
                current = argument.expression
                continue
            }
            guard let name = current.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = constants.initializer(for: name, in: symbols.path, arguments: symbols.arguments)
            else { return current }
            guard seen.insert(binding.offset).inserted else { return nil }
            current = binding.expression
        }
    }
}
