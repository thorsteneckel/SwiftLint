import Foundation
import SwiftLintCore
import SwiftSyntax

/// Tracks straight-line property assignments between constructing a local formatter and parsing an input.
final class LocalDateFormatterSettings: SyntaxVisitor {
    typealias ParserCall = (method: TokenSyntax, base: ExprSyntax, input: ExprSyntax)

    var constants = FileLocalConstants()
    var parsers = [ParserCall]()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              member.declName.baseName.text == "date", let item = node.arguments.onlyElement,
              item.label?.text == "from" else { return }
        parsers.append((member.declName.baseName, base, item.expression))
    }

    func settings(
        for parse: ParserCall, owner: String, properties: Set<String>, path: URL, arguments: [String]
    ) -> [String: ExprSyntax]? {
        func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
        func constructsFormatter(_ expression: ExprSyntax) -> Bool {
            guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  call.trailingClosure == nil,
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate), name.text == owner,
                  let symbol = resolved(name) else { return false }
            return symbol == ["Foundation", owner] || symbol == ["FoundationEssentials", owner]
        }
        guard let symbol = resolved(parse.method), Array(symbol.dropFirst()) == [owner, "date(from:)"],
              let module = symbol.first, ["Foundation", "FoundationEssentials"].contains(module) else { return nil }
        if constructsFormatter(parse.base) {
            return [:]
        }
        guard let receiver = parse.base.as(DeclReferenceExprSyntax.self)?.baseName,
              let binding = constants.initializer(for: receiver, in: path, arguments: arguments),
              constructsFormatter(binding.expression), let first = statement(containing: binding.expression),
              let last = statement(containing: parse.base), let list = last.parent?.as(CodeBlockItemListSyntax.self),
              list.id == first.parent?.id, list.parent?.is(SourceFileSyntax.self) == false,
              references(to: receiver, in: last) == 1 else { return nil }
        var values = [String: ExprSyntax]()
        for item in list where item.position > first.position && item.position < last.position {
            let count = references(to: receiver, in: item)
            guard count > 0 else { continue }
            guard count == 1 else { return nil }
            if parsers.contains(where: { earlier in
                earlier.base.as(DeclReferenceExprSyntax.self)?.baseName.text == receiver.text &&
                    statement(containing: earlier.base)?.id == item.id && resolved(earlier.method) == symbol
            }) {
                continue
            }
            guard let binary = item.item.as(InfixOperatorExprSyntax.self),
                  binary.operator.is(AssignmentExprSyntax.self),
                  let member = binary.leftOperand.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == receiver.text,
                  properties.contains(member.declName.baseName.text),
                  resolved(member.declName.baseName) == [module, owner, member.declName.baseName.text] else {
                return nil
            }
            values[member.declName.baseName.text] = binary.rightOperand
        }
        return values
    }

    private func statement(containing expression: ExprSyntax) -> CodeBlockItemSyntax? {
        var node = expression.parent
        while let current = node {
            if let statement = current.as(CodeBlockItemSyntax.self) {
                return statement
            }
            node = current.parent
        }
        return nil
    }

    private func references(to name: TokenSyntax, in item: CodeBlockItemSyntax) -> Int {
        item.tokens(viewMode: .sourceAccurate).filter { $0.text == name.text }.count
    }
}
