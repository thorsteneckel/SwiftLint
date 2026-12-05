import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Scheme evidence for the immutable URL supplied to a compiler-resolved consumer.
final class URLSchemeEvidence: SyntaxVisitor {
    let path: URL
    let arguments: [String]
    private var constants = FileLocalConstants()
    private var parameters = Set<Int>()
    private(set) var consumers = [FunctionCallExprSyntax]()

    init(path: URL, arguments: [String]) {
        self.path = path
        self.arguments = arguments
        super.init(viewMode: .sourceAccurate)
    }

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: OptionalBindingConditionSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionParameterSyntax) {
        guard node.attributes.isEmpty, !node.type.is(AttributedTypeSyntax.self) else { return }
        parameters.insert((node.secondName ?? node.firstName).positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if node.arguments.first?.label?.text == "contentsOf" ||
            ["open", "data", "dataTask", "download", "downloadTask"].contains(node.calledExpression.lastToken(
                viewMode: .sourceAccurate
            )?.text ?? "") {
            consumers.append(node)
        }
    }

    func symbol(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
    }

    private func value(_ expression: ExprSyntax) -> ExprSyntax {
        var visited = Set<Int>()
        return constants.value(of: expression, in: path, arguments: arguments, visited: &visited) ?? expression
    }

    private func string(_ expression: ExprSyntax) -> String? {
        value(expression).as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    private func isURLMember(_ token: TokenSyntax, name: String) -> Bool {
        guard let fields = symbol(token)?.components, fields.count == 3 else { return false }
        return ["Foundation", "FoundationEssentials"].contains(fields[0]) && fields[1] == "URL" && fields[2] == name
    }

    private func knownScheme(_ expression: ExprSyntax) -> String? {
        let origin = value(expression)
        let unwrapped = origin.as(ForceUnwrapExprSyntax.self)?.expression ?? origin
        guard let call = value(unwrapped).as(FunctionCallExprSyntax.self), let first = call.arguments.first,
              let label = first.label, let fields = symbol(label)?.components, fields.count == 3,
              ["Foundation", "FoundationEssentials"].contains(fields[0]), fields[1] == "URL" else { return nil }
        switch fields[2] {
        case "init(fileURLWithPath:)", "init(fileURLWithPath:isDirectory:)", "init(filePath:directoryHint:relativeTo:)":
            guard let base = call.arguments.first(where: { $0.label?.text == "relativeTo" })?.expression,
                  !base.is(NilLiteralExprSyntax.self), string(first.expression)?.hasPrefix("/") != true
            else { return "file" }
            return nil
        case "init(string:)", "init(string:relativeTo:)", "init(string:encodingInvalidCharacters:)":
            return string(first.expression).flatMap { URL(string: $0)?.scheme?.lowercased() }
        default: return nil
        }
    }

    private func identity(_ expression: ExprSyntax, visited: Set<Int> = []) -> Int? {
        guard let token = expression.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
        if let binding = constants.initializer(for: token, in: path, arguments: arguments) {
            guard !visited.contains(binding.offset) else { return nil }
            return identity(binding.expression, visited: visited.union([binding.offset])) ?? binding.offset
        }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let entry = try? request.sendIfNotDisabled(),
              path.matchesSourceKitFilePath(entry["key.filepath"] as? String),
              let offset = entry["key.offset"] as? Int64, parameters.contains(Int(offset)) else { return nil }
        return Int(offset)
    }

    func permits(_ url: ExprSyntax, at consumer: FunctionCallExprSyntax, schemes: Set<String>) -> Bool {
        if let scheme = knownScheme(url) {
            return schemes.contains(scheme)
        }
        guard let identifier = identity(url) else { return false }
        var ancestor: Syntax? = Syntax(consumer)
        while let node = ancestor {
            if let item = node.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self),
               let index = list.index(of: item) {
                for prior in list[..<index] {
                    if let statement = prior.item.as(GuardStmtSyntax.self),
                       checks(statement.conditions, identifier: identifier, schemes: schemes) {
                        return true
                    }
                }
            }
            if let block = node.as(CodeBlockSyntax.self), let branch = block.parent?.as(IfExprSyntax.self),
               block.id == branch.body.id, checks(branch.conditions, identifier: identifier, schemes: schemes) {
                return true
            }
            if node.is(FunctionDeclSyntax.self) {
                break
            }
            ancestor = node.parent
        }
        return false
    }

    private func checks(_ conditions: ConditionElementListSyntax, identifier: Int, schemes: Set<String>) -> Bool {
        conditions.contains { condition in
            guard let expr = condition.condition.as(ExprSyntax.self) else { return false }
            return proves(expr, identifier: identifier, schemes: schemes)
        }
    }

    private func proves(_ condition: ExprSyntax, identifier: Int, schemes: Set<String>) -> Bool {
        if let group = condition.as(TupleExprSyntax.self), let element = group.elements.onlyElement {
            return proves(element.expression, identifier: identifier, schemes: schemes)
        }
        if let property = condition.as(MemberAccessExprSyntax.self), let base = property.base {
            return schemes.contains("file") && identity(base) == identifier &&
                isURLMember(property.declName.baseName, name: "isFileURL")
        }
        if let infix = condition.as(InfixOperatorExprSyntax.self),
           let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           symbol(operation)?.components.first == "Swift" {
            let lhs = infix.leftOperand
            let rhs = infix.rightOperand
            switch operation.text {
            case "&&": return proves(lhs, identifier: identifier, schemes: schemes) ||
                    proves(rhs, identifier: identifier, schemes: schemes)
            case "||": return proves(lhs, identifier: identifier, schemes: schemes) &&
                    proves(rhs, identifier: identifier, schemes: schemes)
            case "==":
                return permittedComparison(lhs, rhs, identifier: identifier, schemes: schemes) ||
                    permittedComparison(rhs, lhs, identifier: identifier, schemes: schemes)
            default: return false
            }
        }
        guard let call = condition.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              symbol(member.declName.baseName)?.components == ["Swift", "Array", "contains(_:)"],
              let array = value(base).as(ArrayExprSyntax.self), !array.elements.isEmpty else { return false }
        let choices = array.elements.compactMap { string($0.expression) }
        guard choices.count == array.elements.count, choices.allSatisfy({ schemes.contains($0.lowercased()) })
        else { return false }
        let input = value(argument.expression)
        if let coalescing = input.as(InfixOperatorExprSyntax.self),
           let token = coalescing.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           token.text == "??", symbol(token)?.components.first == "Swift",
           let fallback = string(coalescing.rightOperand), !choices.contains(fallback) {
            return isScheme(coalescing.leftOperand, of: identifier)
        }
        return isScheme(input, of: identifier)
    }

    private func permittedComparison(
        _ expression: ExprSyntax, _ literal: ExprSyntax, identifier: Int, schemes: Set<String>
    ) -> Bool {
        guard let text = string(literal), schemes.contains(text.lowercased()) else { return false }
        return isScheme(expression, of: identifier)
    }

    private func isScheme(_ expression: ExprSyntax, of identifier: Int) -> Bool {
        let origin = value(expression)
        if let member = origin.as(MemberAccessExprSyntax.self), let base = member.base {
            return identity(base) == identifier && isURLMember(member.declName.baseName, name: "scheme")
        }
        guard let call = origin.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              symbol(member.declName.baseName)?.components == ["Swift", "String", "lowercased()"] else { return false }
        return isScheme(base.as(OptionalChainingExprSyntax.self)?.expression ?? base, of: identifier)
    }
}
