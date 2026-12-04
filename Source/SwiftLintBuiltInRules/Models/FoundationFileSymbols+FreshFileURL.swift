import SwiftLintCore
import SwiftParser
import SwiftSyntax

extension FoundationFileSymbols {
    /// A newly created URL whose resource cache is private to the query.
    func isFreshFileURL(_ url: ExprSyntax, before item: CodeBlockItemSyntax, constants: FileLocalConstants) -> Bool {
        let expression: ExprSyntax
        if let reference = url.as(DeclReferenceExprSyntax.self) {
            guard let binding = item.precedingUnsharedConstant(named: reference.baseName),
                  let actual = constants.initializer(for: reference.baseName, in: path, arguments: arguments),
                  actual.expression.id == binding.value.id else { return false }
            expression = binding.value
        } else {
            expression = url
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), let first = call.arguments.first,
              isLocalURL(expression, constants: constants) else { return false }
        if let label = first.label?.text, ["fileURLWithPath", "filePath"].contains(label) { return true }
        // An empty appended path may reuse the base URL and its existing cached metadata.
        var visited = Set<Int>()
        guard let value = constants.value(of: first.expression, in: path, arguments: arguments, visited: &visited),
              let component = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
        return !component.isEmpty && component != "." && component != ".."
    }
}

extension CodeBlockItemSyntax {
    /// Find a single-use local constant in the immediately preceding statement.
    func precedingUnsharedConstant(named name: TokenSyntax) -> (item: CodeBlockItemSyntax, value: ExprSyntax)? {
        guard let list = parent?.as(CodeBlockItemListSyntax.self),
              list.parent?.is(CodeBlockSyntax.self) == true || list.parent?.is(ClosureExprSyntax.self) == true,
              let previous = list.prefix(while: { $0.id != id }).last,
              let declaration = previous.item.as(VariableDeclSyntax.self), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, declaration.bindingSpecifier.tokenKind == .keyword(.let),
              let binding = declaration.bindings.onlyElement, binding.accessorBlock == nil,
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == name.text,
              let value = binding.initializer?.value else { return nil }
        let uses = list.tokens(viewMode: .sourceAccurate).filter { token in
            guard token.text == name.text, let reference = token.parent?.as(DeclReferenceExprSyntax.self)
            else { return false }
            return reference.parent?.as(MemberAccessExprSyntax.self)?.declName != reference
        }
        return uses.count == 1 ? (previous, value) : nil
    }
}
