import SwiftLintCore
import SwiftSyntax

/// Resolves constant SDK choices through immutable bindings and exact standard integer conversions.
struct AppleCryptoChoice {
    let symbols: AppleCryptoSymbols
    let constants: FileLocalConstants
    let types: SourceKitExpressionTypes

    func identifier(_ expression: ExprSyntax) -> String? {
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
            guard current.is(DeclReferenceExprSyntax.self) || current.is(MemberAccessExprSyntax.self)
            else { return nil }
            if let usr = symbols.identifier(of: current) { return usr }
            guard let name = current.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = constants.initializer(for: name, in: symbols.path, arguments: symbols.arguments),
                  seen.insert(binding.offset).inserted else { return nil }
            current = binding.expression
        }
    }
}
