import Foundation
import SwiftLintCore
import SwiftSyntax

/// A result returned directly by a configured integer parser, without an intervening closure or handler.
struct IntegerParserResult {
    let owner: FunctionDeclSyntax

    init?(_ expression: some ExprSyntaxProtocol, functions: Set<String>, path: URL, arguments: [String]) {
        let item: CodeBlockItemSyntax?
        if let statement = expression.parent?.as(ReturnStmtSyntax.self) {
            item = statement.parent?.as(CodeBlockItemSyntax.self)
        } else {
            item = expression.parent?.as(CodeBlockItemSyntax.self)
        }
        guard let item, let body = item.parent?.parent?.as(CodeBlockSyntax.self),
              let function = body.parent?.as(FunctionDeclSyntax.self),
              item.item.is(ReturnStmtSyntax.self) || body.statements.onlyElement?.id == item.id,
              let name = ResolvedSymbolPath(at: function.name, in: path, compilerArguments: arguments),
              functions.contains(name.components.joined(separator: ".")) else { return nil }
        owner = function
    }
}
