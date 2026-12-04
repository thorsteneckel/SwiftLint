import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A Foundation character set initialized from statically known Unicode scalars.
struct FoundationCharacterSetLiteral {
    let characters: String
    let argument: ExprSyntax

    init?(_ call: FunctionCallExprSyntax, path: URL, arguments: [String], constants: FileLocalConstants) {
        guard let item = call.arguments.onlyElement, let label = item.label, label.text == "charactersIn"
        else { return nil }
        var visited = Set<Int>()
        guard let value = constants.value(of: item.expression, in: path, arguments: arguments, visited: &visited),
              let characters = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let symbol = ResolvedSymbolPath(at: label, in: path, compilerArguments: arguments, requiringSystem: true),
              symbol.components.count == 3, ["Foundation", "FoundationEssentials"].contains(symbol.components[0]),
              ["CharacterSet", "NSCharacterSet"].contains(symbol.components[1]),
              symbol.components[2] == "init(charactersIn:)" else { return nil }
        self.characters = characters
        argument = item.expression
    }
}
