import Foundation
import SwiftLintCore
import SwiftSyntax

/// A directory-membership predicate or a Foundation URLRelationship computed from a string prefix.
struct DirectoryPathPrefix {
    let member: MemberAccessExprSyntax
    let child: ExprSyntax
    let root: ExprSyntax
    let relationship: (contained: ExprSyntax, other: ExprSyntax)?
    let booleanResult: TokenSyntax?
    let guardConditions: ConditionElementListSyntax?
    let parameters: Set<String>

    init?(_ function: FunctionDeclSyntax) {
        guard let list = function.body?.statements, let last = list.last,
              let value = Self.value(last) else { return nil }
        let condition: ExprSyntax
        var context = Array(list.dropLast())
        if let ternary = value.as(TernaryExprSyntax.self) {
            relationship = (ternary.thenExpression, ternary.elseExpression)
            condition = ternary.condition
        } else if let branch = value.as(IfExprSyntax.self), let result = Self.branch(branch),
                  case let .codeBlock(failure)? = branch.elseBody,
                  let item = failure.statements.onlyElement, let other = Self.value(item) {
            relationship = (result.value, other)
            condition = result.condition
        } else if let preceding = context.last, let previous = Self.value(preceding)?.as(IfExprSyntax.self),
                  previous.elseBody == nil,
                  let result = Self.branch(previous) {
            relationship = (result.value, value)
            condition = result.condition
            context.removeLast()
        } else {
            guard Self.predicates.contains(function.name.text) else { return nil }
            condition = value
            relationship = nil
        }
        if relationship == nil {
            guard let type = function.signature.returnClause?.type,
                  let name = type.as(IdentifierTypeSyntax.self)?.name ?? type.as(MemberTypeSyntax.self)?.name,
                  name.text == "Bool" else { return nil }
            booleanResult = name
        } else {
            booleanResult = nil
        }
        guard let call = condition.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let arg = call.arguments.onlyElement, arg.label == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "hasPrefix",
              let child = member.base else { return nil }
        self.member = member
        self.child = child
        root = arg.expression
        // Parameter guards prove both URL schemes only when no intervening code can replace a checked binding.
        parameters = Set(function.signature.parameterClause.parameters.compactMap { parameter in
            guard parameter.attributes.isEmpty, parameter.modifiers.isEmpty,
                  parameter.type.is(IdentifierTypeSyntax.self) || parameter.type.is(MemberTypeSyntax.self)
            else { return nil }
            return (parameter.secondName ?? parameter.firstName).text
        })
        guardConditions = context.onlyElement?.item.as(GuardStmtSyntax.self)?.conditions
    }

    private static let predicates: Set<String> = [
        "isContainedInDirectory",
        "isDescendant",
        "isDescendantOf",
        "isDescendantOrEqual",
        "isSubdirectory",
    ]

    private static func value(_ item: CodeBlockItemSyntax) -> ExprSyntax? {
        item.item.as(ReturnStmtSyntax.self)?.expression ??
            item.item.as(ExpressionStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
    }

    private static func branch(_ branch: IfExprSyntax) -> (condition: ExprSyntax, value: ExprSyntax)? {
        guard let condition = branch.conditions.onlyElement?.condition.as(ExprSyntax.self),
              let body = branch.body.statements.onlyElement, let value = value(body) else { return nil }
        return (condition, value)
    }

    func reason(
        symbols: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes
    ) -> String? {
        let path = symbols.path
        let args = symbols.arguments
        let method = member.declName.baseName
        guard method.refersToStandardLibrarySymbol(named: "hasPrefix(_:)", in: path, compilerArguments: args)
        else { return nil }
        if let booleanResult, !booleanResult.refersToStandardLibrarySymbol(
            named: "Bool", in: path, compilerArguments: args
        ) {
            return nil
        }
        let fileParameters = checkedFileURLs(symbols)
        func projection(_ expression: ExprSyntax) -> String? {
            var seen = Set<Int>()
            guard let value = constants.value(of: expression, in: path, arguments: args, visited: &seen),
                  let field = value.as(MemberAccessExprSyntax.self), let base = field.base else { return nil }
            let name = field.declName.baseName
            if name.text == "string", types[base] == "System.FilePath",
               name.refersToSystemSymbol(named: "string", inModules: ["System"], in: path, compilerArguments: args) {
                return "System.FilePath"
            }
            guard name.text == "path", types[base] == "Foundation.URL",
                  symbols.isFoundation(name, owner: .url, matching: { $0 == "path" }) else { return nil }
            if value.id == expression.id, let ref = base.as(DeclReferenceExprSyntax.self),
               fileParameters.contains(ref.baseName.text) {
                return "Foundation.URL"
            }
            return symbols.isLocalURL(base, constants: constants) ? "Foundation.URL" : nil
        }
        guard let childKind = projection(child), projection(root) == childKind else { return nil }
        if let relationship {
            guard Self.isResult(relationship.contained, "contains", symbols: symbols, types: types),
                  Self.isResult(relationship.other, "other", symbols: symbols, types: types) else { return nil }
            return "Use FileManager's directory relationship and handle errors when classifying filesystem items"
        }
        return "Compare the path roots and complete components, including equality only if the predicate permits it"
    }

    private func checkedFileURLs(_ symbols: FoundationFileSymbols) -> Set<String> {
        var names = Set<String>()
        func collect(_ expression: ExprSyntax) -> Bool {
            if let infix = expression.as(InfixOperatorExprSyntax.self),
               let join = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
               join.text == "&&", join.refersToStandardLibrarySymbol(
                   named: "&&(_:_:)", in: symbols.path, compilerArguments: symbols.arguments
               ) {
                return collect(infix.leftOperand) && collect(infix.rightOperand)
            }
            guard let field = expression.as(MemberAccessExprSyntax.self),
                  let name = field.base?.as(DeclReferenceExprSyntax.self)?.baseName, parameters.contains(name.text),
                  symbols.isFoundation(field.declName.baseName, owner: .url, matching: { $0 == "isFileURL" })
            else { return false }
            names.insert(name.text)
            return true
        }
        guard let guardConditions else { return [] }
        for item in guardConditions {
            guard let value = item.condition.as(ExprSyntax.self), collect(value) else { return [] }
        }
        return names
    }

    private static func isResult(
        _ expression: ExprSyntax, _ name: String, symbols: FoundationFileSymbols, types: SourceKitExpressionTypes
    ) -> Bool {
        guard types[expression] == "Foundation.FileManager.URLRelationship",
              let field = expression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return false }
        return field.refersToSystemSymbol(
            named: name, inModules: ["Foundation", "Foundation.NSFileManager"],
            in: symbols.path, compilerArguments: symbols.arguments
        )
    }
}
