import SwiftLintCore
import SwiftSyntax

/// Destinations known to consume ordinary Swift strings. Other string-shaped contexts require a project contract.
struct PlainTextOutput {
    let token: TokenSyntax
    private let expected: String?
    private var alias: (use: Int, declaration: Int)?

    init?(_ operation: InfixOperatorExprSyntax, checkReturns: Bool) {
        var root = ExprSyntax(operation)
        while let element = root.parent?.as(LabeledExprSyntax.self), element.label == nil, element.trailingComma == nil,
              let group = element.parent?.parent?.as(TupleExprSyntax.self), group.elements.count == 1 {
            root = ExprSyntax(group)
        }
        if let argument = root.parent?.as(LabeledExprSyntax.self),
           let call = argument.parent?.parent?.as(FunctionCallExprSyntax.self) {
            self.init(call: call, argument: argument)
        } else if let initializer = root.parent?.as(InitializerClauseSyntax.self),
                  let binding = initializer.parent?.as(PatternBindingSyntax.self),
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let variable = binding.parent?.parent?.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                  variable.modifiers.isEmpty, variable.bindingSpecifier.text == "let", variable.bindings.count == 1,
                  let body = variable.parent?.parent?.as(CodeBlockItemListSyntax.self), body.count == 2,
                  body.first?.item.id == variable.id, let call = body.last?.item.as(FunctionCallExprSyntax.self),
                  let argument = call.arguments.onlyElement,
                  let reference = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName,
                  reference.text == name.text {
            self.init(call: call, argument: argument)
            let declaration = name.positionAfterSkippingLeadingTrivia.utf8Offset
            alias = (reference.positionAfterSkippingLeadingTrivia.utf8Offset, declaration)
        } else {
            let item = root.parent?.as(ReturnStmtSyntax.self)?.parent?.as(CodeBlockItemSyntax.self) ??
                root.parent?.as(CodeBlockItemSyntax.self)
            guard checkReturns, let body = item?.parent?.as(CodeBlockItemListSyntax.self), body.count == 1,
                  let function = body.parent?.parent?.as(FunctionDeclSyntax.self),
                  let result = function.signature.returnClause?.type.trimmedDescription,
                  ["String", "Swift.String"].contains(result) else { return nil }
            self.init(token: function.name, expected: nil)
        }
    }

    private init(token: TokenSyntax, expected: String?) {
        self.token = token
        self.expected = expected
    }

    private init?(call: FunctionCallExprSyntax, argument: LabeledExprSyntax) {
        guard let token = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
        let arguments = call.arguments
        let identifier: String
        switch (token.text, argument.label?.text) {
        case ("print", nil) where arguments.count == 1:
            identifier = "s:s5print_9separator10terminatoryypd_S2StF"
        case ("debugPrint", nil) where arguments.count == 1:
            identifier = "s:s10debugPrint_9separator10terminatoryypd_S2StF"
        case ("assert", nil) where arguments.count == 2 && arguments.last?.id == argument.id:
            identifier = "s:s6assert__4file4lineySbyXK_SSyXKs12StaticStringVSutF"
        case ("precondition", nil) where arguments.count == 2 && arguments.last?.id == argument.id:
            identifier = "s:s12precondition__4file4lineySbyXK_SSyXKs12StaticStringVSutF"
        case ("assertionFailure", nil) where arguments.count == 1:
            identifier = "s:s16assertionFailure_4file4lineySSyXK_s12StaticStringVSutF"
        case ("Text", "verbatim") where arguments.count == 1:
            identifier = "s:7SwiftUI4TextV8verbatimACSS_tcfc"
        default:
            return nil
        }
        self.init(token: token, expected: identifier)
    }

    func symbol(in context: PlainTextContext, functions: Set<String>, shift: Int = 0) -> String? {
        if let alias {
            guard let reference = context.symbol(at: alias.use + shift),
                  context.path.matchesSourceKitFilePath(reference.value["key.filepath"] as? String),
                  reference.value["key.offset"] as? Int64 == Int64(alias.declaration) else { return nil }
        }
        if let expected {
            let offset = token.positionAfterSkippingLeadingTrivia.utf8Offset + shift
            return context.systemIdentifiers(at: offset).contains(expected) ? expected : nil
        }
        guard !functions.isEmpty,
              let function = ResolvedSymbolPath(at: token, in: context.path, compilerArguments: context.arguments),
              function.isIndependentDeclarationAtToken, functions.contains(function.preciseIdentifier) ||
                functions.contains(function.components.joined(separator: ".")) else { return nil }
        return function.preciseIdentifier
    }
}
