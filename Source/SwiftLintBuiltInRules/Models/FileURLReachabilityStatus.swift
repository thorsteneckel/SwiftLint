import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A status result accepting an existing target or the symbolic link itself.
struct FileURLReachabilityStatus {
    let result: InfixOperatorExprSyntax
    let operation: TokenSyntax
    let exists: FileStatusPathCall
    private let link: LinkStatus
    private let item: CodeBlockItemSyntax

    init?(_ node: ReturnStmtSyntax) {
        guard let item = node.parent?.as(CodeBlockItemSyntax.self),
              let expression = node.expression?.statusOperand.as(InfixOperatorExprSyntax.self),
              let operation = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              operation.text == "||" else { return nil }
        if let query = FileStatusPathCall(expression.leftOperand, name: "fileExists"),
           let link = LinkStatus(expression.rightOperand) {
            exists = query
            self.link = link
        } else if let query = FileStatusPathCall(expression.rightOperand, name: "fileExists"),
                  let link = LinkStatus(expression.leftOperand) {
            exists = query
            self.link = link
        } else {
            return nil
        }
        self.item = item
        result = expression
        self.operation = operation
    }

    func resolves(file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes) -> Bool {
        let args = file.arguments
        guard types[result] == "Swift.Bool", exists.resolves(file, constants: constants),
              operation.refersToStandardLibrarySymbol(named: "||(_:_:)", in: file.path, compilerArguments: args),
              link.resolves(file, constants: constants, types: types),
              let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let previous = list.prefix(while: { $0.id != item.id }).last,
              let original = constants.initializer(for: exists.url.baseName, in: file.path, arguments: args),
              let other = constants.initializer(for: link.url.baseName, in: file.path, arguments: args),
              other.offset == original.offset,
              let binding = previous.item.as(VariableDeclSyntax.self)?.bindings.onlyElement,
              binding.initializer?.value.id == original.expression.id,
              list.tokens(viewMode: .sourceAccurate).filter({ $0.text == exists.url.baseName.text }).count == 3
        else { return false }
        return file.isFreshFileURL(original.expression, before: item, constants: constants)
    }

    func verify(bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        let start = result.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = result.endPositionBeforeTrailingTrivia.utf8Offset
        let query = "(try? \(exists.url.trimmedDescription).checkResourceIsReachable()) == true"
        guard end <= bytes.count,
              let expr = Parser.parse(source: query).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let proposed = expr.detached.with(\.leadingTrivia, .spaces(start))
        let tokens = proposed.tokens(viewMode: .sourceAccurate)
        guard let method = tokens.first(where: { $0.text == "checkResourceIsReachable" }),
              let compare = tokens.first(where: { $0.text == "==" }) else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: query.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            return SourceKitExpressionTypes(file: path, compilerArguments: args)[proposed] == "Swift.Bool" &&
                symbols.isFoundation(method, owner: .url, matching: { $0 == "checkResourceIsReachable()" }) &&
                compare.refersToStandardLibrarySymbol(named: "==(_:_:)", in: path, compilerArguments: args)
        }
    }
}

struct FileStatusPathCall {
    let method: TokenSyntax
    let manager: ExprSyntax
    let url: DeclReferenceExprSyntax
    let field: TokenSyntax

    init?(_ expression: ExprSyntax, name: String) {
        guard let call = expression.statusOperand.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == name,
              let manager = member.base, let arg = call.arguments.onlyElement, arg.label?.text == "atPath",
              let field = arg.expression.as(MemberAccessExprSyntax.self), field.declName.baseName.text == "path",
              let url = field.base?.as(DeclReferenceExprSyntax.self) else { return nil }
        method = member.declName.baseName
        self.manager = manager
        self.url = url
        self.field = field.declName.baseName
    }

    func resolves(_ file: FoundationFileSymbols, constants: FileLocalConstants) -> Bool {
        file.isKnownManager(manager, constants: constants) &&
            file.isFoundation(method, owner: .manager, matching: { $0 == method.text + "(atPath:)" }) &&
            file.isFoundation(field, owner: .url, matching: { $0 == "path" })
    }
}

private struct LinkStatus {
    let url: DeclReferenceExprSyntax
    let operation: TokenSyntax
    let key: TokenSyntax
    let field: TokenSyntax
    let read: TokenSyntax
    let attributes: FileStatusPathCall?
    let converted: AsExprSyntax?

    init?(_ expression: ExprSyntax) {
        guard let check = expression.statusOperand.as(InfixOperatorExprSyntax.self),
              let operation = check.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              let attempt = check.leftOperand.statusOperand.as(TryExprSyntax.self),
              attempt.questionOrExclamationMark?.text == "?" else { return nil }
        self.operation = operation
        if let expected = check.rightOperand.as(BooleanLiteralExprSyntax.self)?.literal.text,
           (operation.text, expected) == ("==", "true") || (operation.text, expected) == ("??", "false") {
            guard let property = attempt.expression.as(MemberAccessExprSyntax.self),
                  property.declName.baseName.text == "isSymbolicLink",
                  let call = property.base?.as(FunctionCallExprSyntax.self),
                  call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "resourceValues",
                  let url = member.base?.as(DeclReferenceExprSyntax.self),
                  let arg = call.arguments.onlyElement, arg.label?.text == "forKeys",
                  let element = arg.expression.as(ArrayExprSyntax.self)?.elements.onlyElement,
                  let field = element.expression.as(MemberAccessExprSyntax.self), field.base == nil,
                  field.declName.baseName.text == "isSymbolicLinkKey" else { return nil }
            self.url = url
            read = member.declName.baseName
            self.field = property.declName.baseName
            key = field.declName.baseName
            converted = nil
            attributes = nil
        } else {
            guard operation.text == "==", let expected = check.rightOperand.as(MemberAccessExprSyntax.self),
                  expected.base == nil, expected.declName.baseName.text == "typeSymbolicLink",
                  let cast = attempt.expression.statusOperand.as(AsExprSyntax.self),
                  cast.questionOrExclamationMark?.text == "?",
                  let lookup = cast.expression.as(SubscriptCallExprSyntax.self), lookup.trailingClosure == nil,
                  let arg = lookup.arguments.onlyElement, arg.label == nil,
                  let field = arg.expression.as(MemberAccessExprSyntax.self), field.base == nil,
                  field.declName.baseName.text == "type",
                  let call = FileStatusPathCall(lookup.calledExpression, name: "attributesOfItem") else { return nil }
            url = call.url
            read = lookup.leftSquare
            self.field = expected.declName.baseName
            key = field.declName.baseName
            attributes = call
            converted = cast
        }
    }

    func resolves(
        _ file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes
    ) -> Bool {
        let args = file.arguments
        let symbol = "\(operation.text)(_:_:)"
        guard operation.refersToStandardLibrarySymbol(named: symbol, in: file.path, compilerArguments: args)
        else { return false }
        if let attributes, let converted {
            let modules: Set<String> = ["Foundation.NSFileManager", "Foundation"]
            return types[converted] == "Swift.Optional<Foundation.FileAttributeType>" &&
                attributes.resolves(file, constants: constants) &&
                read.refersToStandardLibrarySymbol(named: "subscript(_:)", in: file.path, compilerArguments: args) &&
                [field, key].allSatisfy {
                    $0.refersToSystemSymbol(named: $0.text, inModules: modules, in: file.path, compilerArguments: args)
                }
        }
        return file.isFoundation(read, owner: .url, matching: { $0 == "resourceValues(forKeys:)" }) &&
            field.refersToSystemSymbol(named: field.text, inModules: ["Foundation", "FoundationEssentials"],
                                       in: file.path, compilerArguments: args) &&
            key.refersToSystemSymbol(named: key.text, inModules: ["Foundation.NSURL", "Foundation"],
                                     in: file.path, compilerArguments: args)
    }
}

private extension ExprSyntax {
    var statusOperand: ExprSyntax {
        var value = self
        while let tuple = value.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
              element.label == nil, element.trailingComma == nil {
            value = element.expression
        }
        return value
    }
}
