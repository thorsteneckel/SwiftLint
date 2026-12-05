import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A complete read with a local, regular-file, bounded-size guard and a known optional error contract.
struct SmallFileRead {
    let function: TokenSyntax
    let returned: ExprSyntax
    let open: FunctionCallExprSyntax
    let read: MemberAccessExprSyntax
    let url: TokenSyntax
    let fallback: FunctionCallExprSyntax?
    let close: TokenSyntax?
    let bounds: SmallFileBounds
    let start: Int
    let end: Int

    init?(_ node: FunctionDeclSyntax) {
        guard let block = node.body, let last = block.statements.last,
              let value = last.item.as(ReturnStmtSyntax.self)?.expression else { return nil }
        var prior = Array(block.statements.dropLast())
        let source: ExprSyntax
        if let infix = value.as(InfixOperatorExprSyntax.self),
           infix.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "??",
           let empty = infix.rightOperand.as(FunctionCallExprSyntax.self), empty.arguments.isEmpty,
           empty.calledExpression.lastToken(viewMode: .sourceAccurate)?.text == "Data",
           let inner = infix.leftOperand.as(TupleExprSyntax.self)?.elements.onlyElement?.expression {
            source = inner
            fallback = empty
        } else {
            source = value
            fallback = nil
        }
        guard let attempt = source.as(TryExprSyntax.self), attempt.questionOrExclamationMark?.text == "?",
              let call = attempt.expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "readToEnd",
              let receiver = method.base else { return nil }
        let open: FunctionCallExprSyntax
        if let direct = receiver.as(FunctionCallExprSyntax.self) {
            open = direct
            close = nil
            start = last.positionAfterSkippingLeadingTrivia.utf8Offset
        } else {
            guard fallback == nil, let bound = Self.boundHandle(receiver, prior: &prior) else { return nil }
            open = bound.call
            close = bound.close
            start = bound.start
        }
        guard let input = open.arguments.onlyElement, input.label?.text == "forReadingFrom",
              let url = input.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              node.signature.parameterClause.parameters.contains(where: {
                  ($0.secondName ?? $0.firstName).text == url.text && $0.attributes.isEmpty && $0.modifiers.isEmpty &&
                      ($0.type.is(IdentifierTypeSyntax.self) || $0.type.is(MemberTypeSyntax.self))
              }),
              let bounds = SmallFileBounds(prior, url: url.text) else { return nil }
        function = node.name
        returned = value
        read = method
        self.open = open
        self.url = url
        self.bounds = bounds
        end = last.endPositionBeforeTrailingTrivia.utf8Offset
    }

    private static func boundHandle(
        _ receiver: ExprSyntax, prior: inout [CodeBlockItemSyntax]
    ) -> (call: FunctionCallExprSyntax, close: TokenSyntax, start: Int)? {
        guard prior.count >= 2, let ref = receiver.as(DeclReferenceExprSyntax.self),
              let cleanup = prior.removeLast().item.as(DeferStmtSyntax.self),
              let cleanupTry = cleanup.body.statements.onlyElement?.item.as(TryExprSyntax.self),
              cleanupTry.questionOrExclamationMark?.text == "?",
              let cleanupCall = cleanupTry.expression.as(FunctionCallExprSyntax.self),
              cleanupCall.arguments.isEmpty,
              let close = cleanupCall.calledExpression.as(MemberAccessExprSyntax.self),
              close.declName.baseName.text == "close",
              close.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == ref.baseName.text else { return nil }
        let item = prior.removeLast()
        guard let check = item.item.as(GuardStmtSyntax.self),
              let failure = check.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              failure.expression?.is(NilLiteralExprSyntax.self) == true,
              let binding = check.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
              binding.bindingSpecifier.tokenKind == .keyword(.let),
              binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == ref.baseName.text,
              let attempt = binding.initializer?.value.as(TryExprSyntax.self),
              attempt.questionOrExclamationMark?.text == "?",
              let call = attempt.expression.as(FunctionCallExprSyntax.self) else { return nil }
        return (call, close.declName.baseName, item.positionAfterSkippingLeadingTrivia.utf8Offset)
    }

    func reason(
        symbols: FoundationFileSymbols, types: SourceKitExpressionTypes, maximum: Int, bytes: [UInt8]
    ) -> String? {
        let path = symbols.path
        let args = symbols.arguments
        guard bounds.limit <= maximum,
              let owner = ResolvedSymbolPath(at: function, in: path, compilerArguments: args),
              !owner.isMainActorIsolated,
              let first = open.arguments.onlyElement, let opening = first.label,
              types[first.expression] == "Foundation.URL",
              types[open] == "Foundation.FileHandle", symbols.isFoundation(opening, owner: .handle, matching: {
                  $0 == "init(forReadingFrom:)"
              }), read.declName.baseName.refersToSystemSymbol(
                  named: "readToEnd()", inModules: ["Foundation"], in: path, compilerArguments: args
              ),
              bounds.matches(symbols: symbols) else { return nil }
        if let close, !symbols.isFoundation(close, owner: .handle, matching: { $0 == "close()" }) {
            return nil
        }
        if let fallback {
            guard let empty = fallback.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let infix = returned.as(InfixOperatorExprSyntax.self),
                  let operation = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  operation.refersToStandardLibrarySymbol(named: "??(_:_:)", in: path, compilerArguments: args),
                  Self.isEmptyData(empty, path: path, args: args) else { return nil }
        }
        guard verify(symbols: symbols, bytes: bytes) else { return nil }
        if fallback == nil {
            return "Read this small local file with Data(contentsOf:) and preserve nil for empty input and errors"
        }
        return "Read this small local file with Data(contentsOf:) and retain the existing empty-data error fallback"
    }

    private static func isEmptyData(_ token: TokenSyntax, path: URL, args: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([info] + secondary).contains { symbol in
            symbol["key.is_system"]?.isEqualTo(true) == true && symbol["key.name"]?.isEqualTo("init()") == true &&
                symbol["key.modulename"]?.isEqualTo("Foundation") == true
        }
    }

    private func verify(symbols: FoundationFileSymbols, bytes: [UInt8]) -> Bool {
        let data = "(try? Foundation.Data(contentsOf: \(url.text)))"
        let result = fallback == nil ? "\(data).flatMap { $0.isEmpty ? nil : $0 }" : "\(data) ?? Foundation.Data()"
        let source = "return " + result
        guard end <= bytes.count,
              let statement = Parser.parse(source: source).statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              let expression = statement.detached.with(\.leadingTrivia, .spaces(start)).expression,
              let label = expression.tokens(viewMode: .sourceAccurate).first(where: { $0.text == "contentsOf" })
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: source.utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(
            text, replacing: symbols.path, compilerArguments: symbols.arguments
        ) { path, args in
            let type = SourceKitExpressionTypes(file: path, compilerArguments: args)[expression]
            let expected = fallback == nil ? "Swift.Optional<Foundation.Data>" : "Foundation.Data"
            guard type == expected, label.refersToSystemSymbol(
                named: "init(contentsOf:options:)", inModules: ["Foundation"], in: path, compilerArguments: args
            ) else { return false }
            let tokens = Array(expression.tokens(viewMode: .sourceAccurate))
            func standard(_ text: String, _ symbol: String) -> Bool {
                tokens.first { $0.text == text }?.refersToStandardLibrarySymbol(
                    named: symbol, in: path, compilerArguments: args
                ) == true
            }
            if fallback == nil {
                return standard("flatMap", "flatMap(_:)") && standard("isEmpty", "isEmpty")
            }
            guard standard("??", "??(_:_:)"), let empty = tokens.last(where: { $0.text == "Data" })
            else { return false }
            return Self.isEmptyData(empty, path: path, args: args)
        }
    }
}
