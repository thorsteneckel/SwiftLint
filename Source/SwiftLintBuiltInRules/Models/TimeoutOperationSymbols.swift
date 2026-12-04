import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Uses specialized call signatures so overloads and unrelated closure arguments retain separate contracts.
struct TimeoutOperationSymbols {
    let path: URL
    let arguments: [String]
    let types: SourceKitExpressionTypes
    let config: TimeoutCheckpointConfiguration

    func operation(of call: FunctionCallExprSyntax) -> ClosureExprSyntax? {
        guard call.additionalTrailingClosures.isEmpty else { return nil }
        let closure = call.trailingClosure ?? call.arguments.last?.expression.as(ClosureExprSyntax.self)
        guard let closure, call.arguments.allSatisfy({ argument in
                  !argument.expression.is(ClosureExprSyntax.self) || argument.expression.id == closure.id
              }),
              let token = name(of: call), let usr = cursor(token)?["key.usr"] as? String,
              config.timeoutWrapperUSRs.contains(usr), let signature = function(call.calledExpression),
              signature.effectSpecifiers?.asyncSpecifier != nil, let operation = signature.parameters.last,
              let function = Self.function(operation.type), function.effectSpecifiers?.asyncSpecifier != nil,
              signature.parameters.dropLast().allSatisfy({ parameter in
                  !parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .arrow }
              }) else { return nil }
        return closure
    }

    func configuredWork(_ call: FunctionCallExprSyntax) -> TokenSyntax? {
        guard !config.uninterruptibleCallUSRs.isEmpty, let token = name(of: call),
              let usr = cursor(token)?["key.usr"] as? String, config.uninterruptibleCallUSRs.contains(usr),
              let signature = function(call.calledExpression), signature.effectSpecifiers?.asyncSpecifier == nil
        else { return nil }
        return token
    }

    func taskOperation(_ call: FunctionCallExprSyntax) -> String? {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
              types[base] == "_Concurrency.Task<Swift.Never, Swift.Never>.Type",
              let info = cursor(member.declName.baseName), info["key.is_system"]?.isEqualTo(true) == true,
              ["Swift", "_Concurrency"].contains(info["key.modulename"] as? String),
              let usr = info["key.usr"] as? String, usr.hasPrefix("s:ScT") else { return nil }
        return info["key.name"] as? String
    }

    enum RangeSize {
        case short, long
    }

    func rangeSize(_ loop: ForStmtSyntax) -> RangeSize? {
        guard loop.whereClause == nil, loop.awaitKeyword == nil, loop.tryKeyword == nil,
              let range = loop.sequence.as(InfixOperatorExprSyntax.self),
              let token = range.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              let lower = signedBound(range.leftOperand),
              let upper = signedBound(range.rightOperand),
              lower <= upper, ["..<", "..."].contains(token.text),
              token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path, compilerArguments: arguments)
        else { return nil }
        let closed = token.text == "..."
        guard types[range] == (closed ? "Swift.ClosedRange<Swift.Int>" : "Swift.Range<Swift.Int>") else { return nil }
        guard config.minimumIterations > 0 else { return .short }
        let (distance, overflow) = upper.subtractingReportingOverflow(lower)
        let long = overflow || distance >= Int64(config.minimumIterations) - (closed ? 1 : 0)
        return long ? .long : .short
    }

    private func signedBound(_ expression: ExprSyntax) -> Int64? {
        if let prefix = expression.as(PrefixOperatorExprSyntax.self) {
            // Swift folds an adjacent minus into the integer literal before looking up prefix operators.
            let operand = prefix.expression.positionAfterSkippingLeadingTrivia
            guard prefix.operator.text == "-", types[expression] == "Swift.Int",
                  prefix.operator.endPositionBeforeTrailingTrivia == operand
            else { return nil }
        }
        return expression.signedIntegerLiteralValue
    }

    func hasIntegerWork(_ expression: InfixOperatorExprSyntax) -> Bool {
        guard let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+=", "-=", "*=", "&+=", "&-=", "&*=", "^=", "|=", "&="].contains(token.text),
              let type = types[expression.leftOperand], ["Int", "UInt"].contains(where: { prefix in
                  ["", "8", "16", "32", "64"].contains { type == "Swift." + prefix + $0 }
              }) else { return false }
        return token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path, compilerArguments: arguments)
    }

    private func name(of call: FunctionCallExprSyntax) -> TokenSyntax? {
        call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName ??
            call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName
    }

    private func cursor(_ name: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }

    private func function(_ expression: ExprSyntax) -> FunctionTypeSyntax? {
        guard let spelling = types[expression], spelling.contains("->") else { return nil }
        let statement = Parser.parse(source: "typealias Signature = " + spelling).statements.onlyElement
        guard let alias = statement?.item.as(TypeAliasDeclSyntax.self), !alias.hasError else { return nil }
        return Self.function(alias.initializer.value)
    }

    private static func function(_ type: TypeSyntax) -> FunctionTypeSyntax? {
        let base = type.as(AttributedTypeSyntax.self)?.baseType ?? type
        return base.as(FunctionTypeSyntax.self)
    }
}
