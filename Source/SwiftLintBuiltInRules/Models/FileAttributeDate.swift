import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A Foundation file attribute whose optional Date has an equivalent URL resource value.
struct FileAttributeDate {
    let attribute: String
    let resource: String

    func positions(in file: SwiftLintFile, compilerArguments: [String]) -> [AbsolutePosition] {
        guard let path = file.path, AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree
        else { return [] }
        let finder = DateVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        let candidates = finder.candidates.filter { $0.key.text == attribute }
        guard !candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return candidates.compactMap { candidate in
            guard candidate.resolves(file: symbols, constants: finder.constants, types: types),
                  candidate.verify(resource: resource, bytes: bytes, file: symbols) else { return nil }
            return candidate.call.positionAfterSkippingLeadingTrivia
        }
    }
}

private struct AttributeDateRead {
    let result: ExprSyntax
    let call: FunctionCallExprSyntax
    let key: TokenSyntax
    let subscriptCall: TokenSyntax
    let method: TokenSyntax
    let manager: ExprSyntax
    let path: TokenSyntax
    let url: ExprSyntax
    let firstItem: CodeBlockItemSyntax
    let hasBinding: Bool

    init?(_ expression: ExprSyntax, item: CodeBlockItemSyntax) {
        let outer = expression.withoutParens
        let outerTry = outer.optionalTry
        guard !outer.hasError, let cast = (outerTry ?? outer).as(AsExprSyntax.self),
              cast.questionOrExclamationMark?.text == "?" else { return nil }
        let value = cast.expression.withoutParens
        let innerTry = value.optionalTry
        guard let subscriptCall = (innerTry ?? value).as(SubscriptCallExprSyntax.self),
              subscriptCall.trailingClosure == nil,
              let argument = subscriptCall.arguments.onlyElement, argument.label == nil,
              let key = argument.expression.as(MemberAccessExprSyntax.self), key.base == nil else { return nil }
        var base = subscriptCall.calledExpression.withoutParens
        let chain = base.as(OptionalChainingExprSyntax.self)
        if let chain { base = chain.expression.withoutParens }
        if let name = base.as(DeclReferenceExprSyntax.self)?.baseName {
            guard item.item.as(ReturnStmtSyntax.self)?.expression?.id == expression.id,
                  let binding = item.precedingUnsharedConstant(named: name) else { return nil }
            base = binding.value.withoutParens
            firstItem = binding.item
            hasBinding = true
        } else {
            firstItem = item
            hasBinding = false
        }
        let baseTry = base.optionalTry
        guard outerTry != nil || innerTry != nil || baseTry != nil,
              (baseTry == nil) == (chain == nil),
              let call = (baseTry ?? base).as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              access.declName.baseName.text == "attributesOfItem", let manager = access.base,
              let parameter = call.arguments.onlyElement, parameter.label?.text == "atPath",
              let field = parameter.expression.as(MemberAccessExprSyntax.self), field.declName.baseName.text == "path",
              let url = field.base else { return nil }
        result = expression
        self.call = call
        self.key = key.declName.baseName
        self.subscriptCall = subscriptCall.leftSquare
        method = access.declName.baseName
        self.manager = manager
        path = field.declName.baseName
        self.url = url
    }

    func resolves(file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes) -> Bool {
        let args = file.arguments
        return types[result] == "Swift.Optional<Foundation.Date>" &&
            file.isKnownManager(manager, constants: constants) &&
            file.isFreshFileURL(url, before: firstItem, constants: constants) &&
            file.isFoundation(method, owner: .manager, matching: { $0 == "attributesOfItem(atPath:)" }) &&
            file.isFoundation(path, owner: .url, matching: { $0 == "path" }) &&
            key.refersToSystemSymbol(named: key.text, inModules: ["Foundation.NSFileManager", "Foundation"],
                                     in: file.path, compilerArguments: args) &&
            subscriptCall.refersToStandardLibrarySymbol(named: "subscript(_:)", in: file.path, compilerArguments: args)
    }

    func verify(resource: String, bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        let begin = (hasBinding ? Syntax(firstItem) : Syntax(result)).positionAfterSkippingLeadingTrivia.utf8Offset
        let prefix = hasBinding ? "return " : ""
        let start = begin + prefix.utf8.count
        let end = result.endPositionBeforeTrailingTrivia.utf8Offset
        let url = url.trimmedDescription
        let query = "try? \(url).resourceValues(forKeys: [.\(resource)Key]).\(resource)"
        guard end <= bytes.count,
              let item = Parser.parse(source: query).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let proposed = item.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(begin..<end, with: (prefix + query).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard revised[proposed] == "Swift.Optional<Foundation.Date>" else { return false }
            let offset = start + "try? ".utf8.count + url.utf8.count
            let tokens = proposed.tokens(viewMode: .sourceAccurate).filter {
                $0.positionAfterSkippingLeadingTrivia.utf8Offset >= offset
            }
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            guard let read = tokens.first(where: { $0.text == "resourceValues" }),
                  symbols.isFoundation(read, owner: .url, matching: { $0 == "resourceValues(forKeys:)" }),
                  let key = tokens.first(where: { $0.text == resource + "Key" }),
                  let value = tokens.first(where: { $0.text == resource }) else { return false }
            return key.refersToSystemSymbol(named: key.text, inModules: ["Foundation.NSURL", "Foundation"],
                                            in: path, compilerArguments: args) &&
                value.refersToSystemSymbol(named: resource, inModules: ["Foundation", "FoundationEssentials"],
                                           in: path, compilerArguments: args)
        }
    }
}

private extension ExprSyntax {
    var withoutParens: ExprSyntax {
        var value = self
        while let tuple = value.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
              element.label == nil, element.trailingComma == nil { value = element.expression }
        return value
    }

    var optionalTry: ExprSyntax? {
        guard let operation = `as`(TryExprSyntax.self), operation.questionOrExclamationMark?.text == "?"
        else { return nil }
        return operation.expression.withoutParens
    }
}

private final class DateVisitor: SyntaxVisitor {
    var candidates = [AttributeDateRead]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
        record(node.bindings.onlyElement?.initializer?.value)
    }

    override func visitPost(_ node: ReturnStmtSyntax) { record(node.expression) }
    override func visitPost(_ node: OptionalBindingConditionSyntax) { record(node.initializer?.value) }

    private func record(_ expression: ExprSyntax?) {
        guard let expression else { return }
        var ancestor = expression.parent
        while let node = ancestor {
            if let item = node.as(CodeBlockItemSyntax.self) {
                if let candidate = AttributeDateRead(expression, item: item) { candidates.append(candidate) }
                return
            }
            ancestor = node.parent
        }
    }
}
