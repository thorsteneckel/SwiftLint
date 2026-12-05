import SwiftLintCore
import SwiftSyntax

/// Immutable aliases of inputs, excluding values produced by localization and formatting calls.
struct PlainTextInputs {
    private var constants = FileLocalConstants()
    private var parameters = Set<Int>()

    mutating func record(_ node: FunctionParameterSyntax) {
        parameters.insert((node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    mutating func record(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    func contains(_ reference: TokenSyntax, in context: PlainTextContext) -> Bool {
        var current = reference
        var visited = Set<Int>()
        while let symbol = context.symbol(at: current.positionAfterSkippingLeadingTrivia.utf8Offset),
              context.path.matchesSourceKitFilePath(symbol.value["key.filepath"] as? String),
              let offset = symbol.value["key.offset"] as? Int64, visited.insert(Int(offset)).inserted {
            if parameters.contains(Int(offset)) {
                return true
            }
            guard let binding = constants.initializer(for: current, in: context.path, arguments: context.arguments),
                  let alias = binding.expression.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
            current = alias
        }
        return false
    }
}
