import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A function parameter whose value enters a process-launching component from outside its trust boundary.
struct ProcessInputParameter: Equatable, Sendable, AcceptableByConfigurationElement {
    let function: String
    let parameter: String

    init(fromAny value: Any, context ruleID: String) throws(Issue) {
        guard let item = value as? [String: String], Set(item.keys) == ["function", "parameter"],
              let function = item["function"], function.contains("."), function.hasSuffix(")"),
              let parameter = item["parameter"], !parameter.isEmpty, parameter != "_"
        else { throw .invalidConfiguration(ruleID: ruleID) }
        self.function = function
        self.parameter = parameter
    }

    func asOption() -> OptionType {
        .nest {
            "function" => .string(function)
            "parameter" => .string(parameter)
        }
    }
}

struct ProcessInputOrigins {
    let calls: FoundationProcessCalls
    let types: SourceKitExpressionTypes
    let appends: Set<ByteCount>
    let policies: [String: [ProcessInputParameter]]

    init(file: SwiftLintFile, calls: FoundationProcessCalls, configured: [ProcessInputParameter]) {
        self.calls = calls
        types = SourceKitExpressionTypes(file: calls.path, compilerArguments: calls.arguments)
        appends = StandardStringInterpolation.standardAppends(in: file, path: calls.path,
                                                              compilerArguments: calls.arguments)
        policies = Dictionary(grouping: configured, by: \.function)
    }

    func parameters(in call: FunctionCallExprSyntax) -> Set<Int> {
        var ancestor = Syntax(call).parent
        while let node = ancestor {
            if let function = node.as(FunctionDeclSyntax.self) {
                guard let owner = calls.symbol(function.name)?.components.joined(separator: "."),
                      let settings = policies[owner] else { return [] }
                let names = Set(settings.map(\.parameter))
                let offsets = Set(function.signature.parameterClause.parameters.compactMap { parameter -> Int? in
                    guard parameter.attributes.isEmpty, !parameter.type.is(AttributedTypeSyntax.self)
                    else { return nil }
                    let name = parameter.secondName ?? parameter.firstName
                    return names.contains(name.text) ? name.positionAfterSkippingLeadingTrivia.utf8Offset : nil
                })
                let guards = function.body?.statements.filter { $0.endPosition <= call.position } ?? []
                let checked = guards.compactMap { $0.item.as(GuardStmtSyntax.self) }.flatMap { statement in
                    statement.conditions.compactMap { $0.condition.as(ExprSyntax.self).flatMap(guardedOffset) }
                }
                return offsets.subtracting(checked)
            }
            ancestor = node.parent
        }
        return []
    }

    private func guardedOffset(_ expression: ExprSyntax) -> Int? {
        if let comparison = expression.as(InfixOperatorExprSyntax.self),
           let operation = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           operation.text == "==", calls.symbol(operation)?.components.first == "Swift" {
            let lhs = comparison.leftOperand
            let rhs = comparison.rightOperand
            if types[lhs] == "Swift.String", types[rhs] == "Swift.String", calls.string(lhs) != nil {
                return offset(rhs)
            }
            if types[lhs] == "Swift.String", types[rhs] == "Swift.String", calls.string(rhs) != nil {
                return offset(lhs)
            }
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), let item = call.arguments.onlyElement,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = method.base, types[base] == "Swift.Array<Swift.String>",
              let options = calls.value(base)?.as(ArrayExprSyntax.self), !options.elements.isEmpty,
              options.elements.allSatisfy({ calls.string($0.expression) != nil }),
              calls.symbol(method.declName.baseName)?.components == ["Swift", "Array", "contains(_:)"]
        else { return nil }
        return offset(item.expression)
    }

    private func offset(_ expression: ExprSyntax) -> Int? {
        guard let name = expression.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
        let cursor = Request.cursorInfoWithoutSymbolGraph(
            file: calls.path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia),
            arguments: calls.arguments
        )
        guard let info = try? cursor.sendIfNotDisabled(), info["key.filepath"] as? String == calls.path.filepath,
              let offset = info["key.offset"] as? Int64 else { return nil }
        return Int(offset)
    }

    func reaches(_ expression: ExprSyntax, parameters: Set<Int>, visited: Set<Int> = [], depth: Int = 0) -> Bool {
        guard !parameters.isEmpty, depth < 40 else { return false }
        if let reference = expression.as(DeclReferenceExprSyntax.self)?.baseName {
            if let binding = calls.constants.initializer(for: reference, in: calls.path, arguments: calls.arguments) {
                guard !visited.contains(binding.offset) else { return false }
                return reaches(binding.expression, parameters: parameters,
                               visited: visited.union([binding.offset]), depth: depth + 1)
            }
            return offset(expression).map(parameters.contains) == true
        }
        if let group = expression.as(TupleExprSyntax.self), let item = group.elements.onlyElement,
           item.label == nil, item.trailingComma == nil {
            return reaches(item.expression, parameters: parameters, visited: visited, depth: depth + 1)
        }
        if let infix = expression.as(InfixOperatorExprSyntax.self), types[expression] == "Swift.String",
           let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "+",
           let symbol = calls.symbol(token), symbol.components.first == "Swift", symbol.components.last == "+(_:_:)" {
            return [infix.leftOperand, infix.rightOperand].contains {
                reaches($0, parameters: parameters, visited: visited, depth: depth + 1)
            }
        }
        guard let literal = expression.as(StringLiteralExprSyntax.self), !literal.hasError,
              types[literal] == "Swift.String" else { return false }
        return literal.segments.contains { item in
            guard let part = item.as(ExpressionSegmentSyntax.self), let argument = part.expressions.onlyElement,
                  argument.label == nil, types[argument.expression] == "Swift.String",
                  appends.contains(ByteCount(part.leftParen.positionAfterSkippingLeadingTrivia)),
                  let initializer = StandardStringInterpolation.symbol(
                      at: part.backslash, path: calls.path, compilerArguments: calls.arguments
                  ), initializer.usr == "s:SS19stringInterpolationSSs013DefaultStringB0V_tcfc" else { return false }
            return reaches(argument.expression, parameters: parameters, visited: visited, depth: depth + 1)
        }
    }
}
