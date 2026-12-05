import SwiftLintCore
import SwiftSyntax

/// A directory out parameter scoped to a Boolean or optional Boolean return expression.
struct FileURLDirectoryPredicate {
    let result: ExprSyntax
    let query: FunctionCallExprSyntax
    let manager: ExprSyntax
    let method: TokenSyntax
    let url: ExprSyntax
    let path: TokenSyntax
    let value: MemberAccessExprSyntax
    let flagInitializer: ExprSyntax
    let resolved: FunctionCallExprSyntax
    let precedingQuery: AbsolutePosition?
    let conjunction: TokenSyntax?
    let returnsOptional: Bool

    var resultType: String { returnsOptional ? "Swift.Optional<Swift.Bool>" : "Swift.Bool" }

    init?(_ node: ReturnStmtSyntax) {
        guard let result = node.expression, !result.hasError,
              let item = node.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self) else { return nil }
        var prior = list.prefix { $0.id != item.id }
        var start: AbsolutePosition?
        var test: ExprSyntax
        let success: ExprSyntax
        if let check = result.as(InfixOperatorExprSyntax.self),
           let operation = check.operator.as(BinaryOperatorExprSyntax.self)?.operator, operation.text == "&&" {
            test = check.leftOperand
            success = check.rightOperand
            conjunction = operation
            returnsOptional = false
        } else if let check = result.as(TernaryExprSyntax.self) {
            guard check.elseExpression.is(NilLiteralExprSyntax.self) ||
                check.elseExpression.as(BooleanLiteralExprSyntax.self)?.literal.text == "false" else { return nil }
            test = check.condition
            success = check.thenExpression
            conjunction = nil
            returnsOptional = check.elseExpression.is(NilLiteralExprSyntax.self)
        } else if let item = prior.last, let guardTest = Self.guardReturningFalse(item) {
            start = item.positionAfterSkippingLeadingTrivia
            prior = prior.dropLast()
            test = guardTest
            success = result
            conjunction = nil
            returnsOptional = false
        } else {
            return nil
        }
        if let name = test.as(DeclReferenceExprSyntax.self)?.baseName.text {
            guard start == nil, let item = prior.last, let call = Self.existenceBinding(item, named: name),
                  list.tokens(viewMode: .sourceAccurate).filter({ $0.text == name }).count == 2 else { return nil }
            start = item.positionAfterSkippingLeadingTrivia
            prior = prior.dropLast()
            test = call
        }
        precedingQuery = start
        guard let call = test.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let manager = member.base,
              member.declName.baseName.text == "fileExists", call.arguments.count == 2,
              let first = call.arguments.first, first.label?.text == "atPath",
              let field = first.expression.as(MemberAccessExprSyntax.self), field.declName.baseName.text == "path",
              let url = field.base, let last = call.arguments.last, last.label?.text == "isDirectory",
              let pointer = last.expression.as(InOutExprSyntax.self)?.expression.as(DeclReferenceExprSyntax.self),
              let view = success.as(MemberAccessExprSyntax.self), view.declName.baseName.text == "boolValue",
              view.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == pointer.baseName.text else { return nil }
        let flag = pointer.baseName.text
        guard let (input, resolution) = Self.freshInputs(prior.suffix(2), flag: flag, url: url),
              list.tokens(viewMode: .sourceAccurate).filter({ $0.text == flag }).count == 3 else { return nil }
        self.result = result
        query = call
        self.manager = manager
        method = member.declName.baseName
        self.url = url
        path = field.declName.baseName
        value = view
        flagInitializer = input
        resolved = resolution
    }

    private static func guardReturningFalse(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        guard let statement = item.item.as(GuardStmtSyntax.self), let condition = statement.conditions.onlyElement,
              let fallback = statement.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              fallback.expression?.as(BooleanLiteralExprSyntax.self)?.literal.text == "false" else { return nil }
        return condition.condition.as(ExprSyntax.self)
    }

    private static func existenceBinding(_ item: CodeBlockItemSyntax, named name: String) -> ExprSyntax? {
        guard let declaration = item.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, declaration.bindingSpecifier.tokenKind == .keyword(.let),
              let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name else { return nil }
        return binding.initializer?.value
    }

    private static func freshInputs(
        _ items: Slice<CodeBlockItemListSyntax>, flag: String, url: ExprSyntax
    ) -> (ExprSyntax, FunctionCallExprSyntax)? {
        var flagValue: ExprSyntax?
        var call = url.as(FunctionCallExprSyntax.self)
        for item in items.reversed() {
            guard let declaration = item.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
                  declaration.modifiers.isEmpty, let binding = declaration.bindings.onlyElement,
                  binding.accessorBlock == nil, let value = binding.initializer?.value,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text else { return nil }
            if declaration.bindingSpecifier.tokenKind == .keyword(.var), name == flag,
               value.as(BooleanLiteralExprSyntax.self)?.literal.text == "false" {
                flagValue = value
            } else if declaration.bindingSpecifier.tokenKind == .keyword(.let),
                      url.as(DeclReferenceExprSyntax.self)?.baseName.text == name, call == nil {
                call = value.as(FunctionCallExprSyntax.self)
            } else {
                return nil
            }
            if let flagValue, let call {
                return (flagValue, call)
            }
        }
        return nil
    }

    func resolves(
        _ file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes
    ) -> Bool {
        let resolveName = "resolvingSymlinksInPath()"
        guard resolved.arguments.isEmpty, resolved.trailingClosure == nil,
              let resolve = resolved.calledExpression.as(MemberAccessExprSyntax.self), let base = resolve.base,
              types[result] == resultType, types[flagInitializer] == "ObjectiveC.ObjCBool",
              file.isLocalURL(base, constants: constants),
              file.isFoundation(resolve.declName.baseName, owner: .url, matching: { $0 == resolveName }),
              file.isKnownManager(manager, constants: constants),
              file.isFoundation(method, owner: .manager, matching: { $0 == "fileExists(atPath:isDirectory:)" }),
              file.isFoundation(path, owner: .url, matching: { $0 == "path" }),
              value.declName.baseName.refersToSystemSymbol(
                  named: "boolValue", inModules: ["ObjectiveC"], in: file.path, compilerArguments: file.arguments
              )
        else { return false }
        return conjunction?.refersToStandardLibrarySymbol(named: "&&(_:_:)", in: file.path,
                                                          compilerArguments: file.arguments) != false
    }
}
