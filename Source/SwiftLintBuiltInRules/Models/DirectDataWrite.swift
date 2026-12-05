import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A one-shot Foundation file write whose bytes already have Swift's Data type.
struct DirectDataWrite {
    let call: FunctionCallExprSyntax
    let member: MemberAccessExprSyntax
    let input: ExprSyntax
    let url: ExprSyntax
    let option: LabeledExprSyntax
    let item: CodeBlockItemSyntax

    init?(_ call: FunctionCallExprSyntax) {
        guard !call.hasError, call.trailingClosure == nil, call.arguments.count == 2,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "write",
              let input = member.base, let first = call.arguments.first, first.label?.text == "to",
              let option = call.arguments.last, ["options", "atomically"].contains(option.label?.text),
              let item = sequence(first: Syntax(call), next: \.parent)
                .compactMap({ $0.as(CodeBlockItemSyntax.self) }).first
        else { return nil }
        self.call = call
        self.member = member
        self.input = input
        url = first.expression
        self.option = option
        self.item = item
    }

    private static let dataModules: Set<String> = ["Foundation.NSData", "Foundation"]

    func reason(
        symbols: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes, bytes: [UInt8]
    ) -> String? {
        let boolean = option.label?.text == "atomically"
        let api = boolean ? "write(to:atomically:)" : "write(to:options:)"
        guard nsSymbol(member.declName.baseName, api, symbols),
              types[url] == "Foundation.URL", types[input] == "Foundation.NSData",
              let bridge = bridgedValue(constants, symbols: symbols, types: types),
              localURL(symbols, constants: constants, skipBinding: bridge.binding),
              let flags = optionSpelling(symbols),
              verifies(data: bridge.data, flags: flags, symbols: symbols, bytes: bytes)
        else { return nil }
        if boolean {
            return "Write Data directly with \(flags), retaining the Boolean success result"
        }
        return "Write Data directly to the file URL with the same writing options and error handling"
    }

    private func bridgedValue(
        _ constants: FileLocalConstants, symbols: FoundationFileSymbols, types: SourceKitExpressionTypes
    ) -> (data: ExprSyntax, binding: CodeBlockItemSyntax?)? {
        var value = input
        var itemBinding: CodeBlockItemSyntax?
        if let ref = input.as(DeclReferenceExprSyntax.self) {
            guard let binding = item.precedingUnsharedConstant(named: ref.baseName),
                  let selected = constants.initializer(for: ref.baseName, in: symbols.path,
                                                       arguments: symbols.arguments),
                  selected.expression.id == binding.value.id else { return nil }
            value = binding.value
            itemBinding = binding.item
        }
        if let group = value.as(TupleExprSyntax.self), let only = group.elements.onlyElement,
           only.label == nil, only.trailingComma == nil {
            value = only.expression
        }
        let data: ExprSyntax
        if let cast = value.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil,
           let name = cast.type.lastToken(viewMode: .sourceAccurate), nsSymbol(name, "NSData", symbols) {
            data = cast.expression
        } else if let copy = value.as(FunctionCallExprSyntax.self), let arg = copy.arguments.onlyElement,
                  let label = arg.label, label.text == "data",
                  let name = copy.calledExpression.lastToken(viewMode: .sourceAccurate),
                  nsSymbol(name, "NSData", symbols), nsSymbol(label, "init(data:)", symbols) {
            data = arg.expression
        } else {
            return nil
        }
        guard types[data] == "Foundation.Data" else { return nil }
        return (data, itemBinding)
    }

    private func nsSymbol(_ token: TokenSyntax, _ name: String, _ symbols: FoundationFileSymbols) -> Bool {
        token.refersToSystemSymbol(
            named: name, inModules: Self.dataModules, in: symbols.path, compilerArguments: symbols.arguments
        )
    }

    private func localURL(
        _ symbols: FoundationFileSymbols, constants: FileLocalConstants, skipBinding: CodeBlockItemSyntax?
    ) -> Bool {
        if symbols.isLocalURL(url, constants: constants) {
            return true
        }
        guard let ref = url.as(DeclReferenceExprSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let function = list.parent?.parent?.as(FunctionDeclSyntax.self),
              function.signature.parameterClause.parameters.contains(where: {
                  ($0.secondName ?? $0.firstName).text == ref.baseName.text &&
                      $0.attributes.isEmpty && $0.modifiers.isEmpty &&
                      ($0.type.is(IdentifierTypeSyntax.self) || $0.type.is(MemberTypeSyntax.self))
              }) else { return false }
        let preceding = list.prefix { $0.id != item.id }.filter { $0.id != skipBinding?.id }
        guard let check = preceding.onlyElement?.item.as(GuardStmtSyntax.self),
              let field = check.conditions.onlyElement?.condition.as(MemberAccessExprSyntax.self),
              field.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == ref.baseName.text else { return false }
        return symbols.isFoundation(field.declName.baseName, owner: .url, matching: { $0 == "isFileURL" })
    }

    private func optionSpelling(_ symbols: FoundationFileSymbols) -> String? {
        let value = option.expression
        if option.label?.text == "atomically" {
            guard let atomically = value.as(BooleanLiteralExprSyntax.self) else { return nil }
            return atomically.literal.text == "true" ? ".atomic" : "[]"
        }
        let flag: ExprSyntax
        if let array = value.as(ArrayExprSyntax.self) {
            if array.elements.isEmpty {
                return "[]"
            }
            guard let item = array.elements.onlyElement else { return nil }
            flag = item.expression
        } else {
            flag = value
        }
        guard let name = flag.as(MemberAccessExprSyntax.self)?.declName.baseName,
              ["atomic", "withoutOverwriting"].contains(name.text),
              nsSymbol(name, name.text, symbols) else { return nil }
        return value.trimmedDescription
    }

    private func verifies(data: ExprSyntax, flags: String, symbols: FoundationFileSymbols, bytes: [UInt8]) -> Bool {
        let invocation = "(\(data.trimmedDescription)).write(to: \(url.trimmedDescription), options: \(flags))"
        let boolean = option.label?.text == "atomically"
        let replacement = boolean ? "((try? \(invocation)) != nil)" : invocation
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= bytes.count,
              let parsed = Parser.parse(source: replacement).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let expression = parsed.detached.with(\.leadingTrivia, .spaces(start))
        let tokens = Array(expression.tokens(viewMode: .sourceAccurate))
        guard let method = tokens.last(where: { $0.text == "write" }) else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(
            text, replacing: symbols.path, compilerArguments: symbols.arguments
        ) { path, args in
            let types = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard types[expression] == (boolean ? "Swift.Bool" : "()"),
                  method.refersToSystemSymbol(
                      named: "write(to:options:)", inModules: ["Foundation"], in: path, compilerArguments: args
                  ) else { return false }
            guard boolean else { return true }
            if flags == ".atomic" {
                guard let flag = tokens.last(where: { $0.text == "atomic" }), flag.refersToSystemSymbol(
                    named: "atomic", inModules: Self.dataModules, in: path, compilerArguments: args
                ) else { return false }
            }
            return tokens.last(where: { $0.text == "!=" })?.refersToStandardLibrarySymbol(
                named: "!=(_:_:)", in: path, compilerArguments: args
            ) == true
        }
    }
}
