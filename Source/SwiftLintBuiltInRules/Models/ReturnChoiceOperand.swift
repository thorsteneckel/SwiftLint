import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// A return-choice operand whose references, operations and contextual expression types can be compared after an edit.
struct ReturnChoiceOperand {
    struct Context {
        let path: URL
        let arguments: [String]
        let types: SourceKitExpressionTypes
        let functions: Set<Int>?

        init(path: URL, arguments: [String], functions: Set<Int>? = nil) {
            self.path = path
            self.arguments = arguments
            self.functions = functions
            types = SourceKitExpressionTypes(file: path, compilerArguments: arguments)
        }
    }

    let root: ExprSyntax
    private(set) var references = [TokenSyntax]()
    private var operators = [TokenSyntax]()
    private var callees = Set<AbsolutePosition>()
    private var expressions = [ExprSyntax]()

    init?(_ root: ExprSyntax) {
        self.root = root
        var pending = [root]
        while let expression = pending.popLast() {
            expressions.append(expression)
            if let reference = expression.as(DeclReferenceExprSyntax.self), reference.argumentNames == nil {
                references.append(reference.baseName)
            } else if let call = expression.as(FunctionCallExprSyntax.self),
                      call.calledExpression.is(DeclReferenceExprSyntax.self),
                      call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty {
                callees.insert(call.calledExpression.positionAfterSkippingLeadingTrivia)
                pending.append(call.calledExpression)
                pending.append(contentsOf: call.arguments.map(\.expression))
            } else if let infix = expression.as(InfixOperatorExprSyntax.self),
                      let operation = infix.operator.as(BinaryOperatorExprSyntax.self) {
                operators.append(operation.operator)
                pending.append(contentsOf: [infix.leftOperand, infix.rightOperand])
            } else if let prefix = expression.as(PrefixOperatorExprSyntax.self) {
                operators.append(prefix.operator)
                pending.append(prefix.expression)
            } else if let group = expression.as(TupleExprSyntax.self), let only = group.elements.onlyElement,
                      only.label == nil {
                pending.append(only.expression)
            } else if let attempt = expression.as(TryExprSyntax.self) {
                pending.append(attempt.expression)
            } else if let awaited = expression.as(AwaitExprSyntax.self) {
                pending.append(awaited.expression)
            } else if !Self.isLiteral(expression) {
                return nil
            }
        }
    }

    private static func isLiteral(_ expression: ExprSyntax) -> Bool {
        if let string = expression.as(StringLiteralExprSyntax.self) {
            return string.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
        }
        return expression.is(IntegerLiteralExprSyntax.self) || expression.is(FloatLiteralExprSyntax.self) ||
            expression.is(BooleanLiteralExprSyntax.self) || expression.is(NilLiteralExprSyntax.self)
    }

    func signature(in context: Context, parameters: Set<Int>, shift: Int) -> [String]? {
        var signature = [String]()
        for expression in expressions {
            let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset + shift
            let end = expression.endPositionBeforeTrailingTrivia.utf8Offset + shift
            guard let type = context.types[start..<end] else { return nil }
            signature.append(type)
        }
        for reference in references {
            guard let info = cursor(reference, shift: shift, in: context),
                  context.path.matchesSourceKitFilePath(info["key.filepath"] as? String),
                  let offset = info["key.offset"] as? Int64,
                  let identifier = info["key.usr"] as? String else { return nil }
            if !parameters.contains(Int(offset)) {
                guard callees.contains(reference.positionAfterSkippingLeadingTrivia),
                      info["key.kind"]?.isEqualTo("source.lang.swift.ref.function.free") == true,
                      context.functions?.contains(Int(offset)) != false else { return nil }
            }
            signature.append(identifier)
        }
        for operation in operators {
            guard let info = cursor(operation, shift: shift, in: context),
                  info["key.modulename"]?.isEqualTo("Swift") == true, info["key.is_system"]?.isEqualTo(true) == true,
                  let identifier = info["key.usr"] as? String else { return nil }
            signature.append(identifier)
        }
        return signature
    }

    private func cursor(
        _ token: TokenSyntax, shift: Int, in context: Context
    ) -> [String: any SourceKitRepresentable]? {
        let offset = token.positionAfterSkippingLeadingTrivia.utf8Offset + shift
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: context.path.filepath, offset: ByteCount(offset), arguments: context.arguments
        )
        return try? request.sendIfNotDisabled()
    }
}
