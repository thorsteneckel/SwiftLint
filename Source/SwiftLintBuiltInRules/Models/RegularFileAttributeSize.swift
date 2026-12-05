import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A single attribute dictionary checked for regular-file type before returning its logical size.
struct RegularFileAttributeSize {
    let firstItem: CodeBlockItemSyntax
    let returned: ReturnStmtSyntax
    let returnType: TokenSyntax
    let call: FunctionCallExprSyntax
    let manager: ExprSyntax
    let method: TokenSyntax
    let url: ExprSyntax
    let path: TokenSyntax
    let kind: FileAttributeCast
    let size: FileAttributeCast
    let regular: TokenSyntax
    let comparison: TokenSyntax

    init?(_ node: ReturnStmtSyntax) {
        guard let value = node.expression, let item = node.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let function = list.parent?.parent?.as(FunctionDeclSyntax.self),
              let optional = function.signature.returnClause?.type.as(OptionalTypeSyntax.self),
              let int = optional.wrappedType.lastToken(viewMode: .sourceAccurate), int.text == "Int",
              let context = SizeContext(value, prior: list.prefix(while: { $0.id != item.id })),
              let condition = context.condition.sizeOperand.as(InfixOperatorExprSyntax.self),
              let operation = condition.operator.as(BinaryOperatorExprSyntax.self)?.operator, operation.text == "==",
              let regular = condition.rightOperand.as(MemberAccessExprSyntax.self), regular.base == nil,
              regular.declName.baseName.text == "typeRegular",
              let kind = FileAttributeCast(condition.leftOperand, name: "type"),
              let size = FileAttributeCast(context.value, name: "size"),
              kind.optional == context.optional, size.optional == context.optional,
              kind.binding.text == context.name.text, size.binding.text == context.name.text,
              list.tokens(viewMode: .sourceAccurate).filter({ $0.text == context.name.text }).count == 3,
              let attempt = context.query.as(TryExprSyntax.self), attempt.questionOrExclamationMark?.text == "?",
              let call = attempt.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let manager = member.base,
              member.declName.baseName.text == "attributesOfItem", let first = call.arguments.onlyElement,
              first.label?.text == "atPath", let path = first.expression.as(MemberAccessExprSyntax.self),
              path.declName.baseName.text == "path", let url = path.base else { return nil }
        firstItem = context.item
        returned = node
        returnType = int
        self.call = call
        self.manager = manager
        method = member.declName.baseName
        self.url = url
        self.path = path.declName.baseName
        self.kind = kind
        self.size = size
        self.regular = regular.declName.baseName
        comparison = operation
    }

    func resolves(file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes) -> Bool {
        let args = file.arguments
        let modules: Set<String> = ["Foundation.NSFileManager", "Foundation"]
        return types[kind.cast] == "Swift.Optional<Foundation.FileAttributeType>" &&
            types[size.cast] == "Swift.Optional<Swift.Int>" &&
            file.isFreshFileURL(url, before: firstItem, constants: constants) &&
            file.isKnownManager(manager, constants: constants) &&
            file.isFoundation(method, owner: .manager, matching: { $0 == "attributesOfItem(atPath:)" }) &&
            file.isFoundation(path, owner: .url, matching: { $0 == "path" }) &&
            [kind.field, size.field, regular].allSatisfy {
                $0.refersToSystemSymbol(named: $0.text, inModules: modules, in: file.path, compilerArguments: args)
            } && [kind.bracket, size.bracket].allSatisfy {
                $0.refersToStandardLibrarySymbol(named: "subscript(_:)", in: file.path, compilerArguments: args)
            } && comparison.refersToStandardLibrarySymbol(named: "==(_:_:)", in: file.path, compilerArguments: args) &&
            returnType.refersToStandardLibrarySymbol(named: "Int", in: file.path, compilerArguments: args)
    }

    func verify(bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        let start = firstItem.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = returned.endPositionBeforeTrailingTrivia.utf8Offset
        let url = url.trimmedDescription
        let query = "(try? \(url).resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])).flatMap { " +
            "$0.isRegularFile == true ? $0.fileSize : nil }"
        guard end <= bytes.count,
              let node = Parser.parse(source: query).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let offset = start + "return ".utf8.count
        let proposed = node.detached.with(\.leadingTrivia, .spaces(offset))
        var preview = bytes
        preview.replaceSubrange(start..<end, with: ("return " + query).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard revised[proposed] == "Swift.Optional<Swift.Int>" else { return false }
            let cutoff = offset + "(try? ".utf8.count + url.utf8.count
            let tokens = proposed.tokens(viewMode: .sourceAccurate).filter {
                $0.positionAfterSkippingLeadingTrivia.utf8Offset >= cutoff
            }
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            guard let read = tokens.first(where: { $0.text == "resourceValues" }),
                  symbols.isFoundation(read, owner: .url, matching: { $0 == "resourceValues(forKeys:)" })
            else { return false }
            func check(_ name: String, _ symbol: String, _ modules: Set<String>) -> Bool {
                guard let token = tokens.first(where: { $0.text == name }) else { return false }
                return token.refersToSystemSymbol(named: symbol, inModules: modules, in: path, compilerArguments: args)
            }
            let keys: Set<String> = ["Foundation.NSURL", "Foundation"]
            let values: Set<String> = ["Foundation", "FoundationEssentials"]
            return check("isRegularFileKey", "isRegularFileKey", keys) && check("fileSizeKey", "fileSizeKey", keys) &&
                check("isRegularFile", "isRegularFile", values) && check("fileSize", "fileSize", values) &&
                check("==", "==(_:_:)", ["Swift"]) && check("flatMap", "flatMap(_:)", ["Swift"])
        }
    }
}

struct FileAttributeCast {
    let cast: AsExprSyntax
    let field: TokenSyntax
    let bracket: TokenSyntax
    let binding: TokenSyntax
    let optional: Bool

    init?(_ expression: ExprSyntax, name: String) {
        guard let cast = expression.sizeOperand.as(AsExprSyntax.self), cast.questionOrExclamationMark?.text == "?",
              let lookup = cast.expression.as(SubscriptCallExprSyntax.self), lookup.trailingClosure == nil,
              let arg = lookup.arguments.onlyElement, arg.label == nil,
              let field = arg.expression.as(MemberAccessExprSyntax.self), field.base == nil,
              field.declName.baseName.text == name else { return nil }
        let chain = lookup.calledExpression.as(OptionalChainingExprSyntax.self)
        guard let ref = (chain?.expression ?? lookup.calledExpression).as(DeclReferenceExprSyntax.self)
        else { return nil }
        self.cast = cast
        self.field = field.declName.baseName
        bracket = lookup.leftSquare
        binding = ref.baseName
        optional = chain != nil
    }
}

private struct SizeContext {
    let item: CodeBlockItemSyntax
    let query: ExprSyntax
    let name: TokenSyntax
    let condition: ExprSyntax
    let value: ExprSyntax
    let optional: Bool

    init?(_ result: ExprSyntax, prior: Slice<CodeBlockItemListSyntax>) {
        guard let last = prior.last else { return nil }
        let binding: PatternBindingSyntax
        if let check = result.as(TernaryExprSyntax.self), check.elseExpression.is(NilLiteralExprSyntax.self),
           let saved = Self.savedAttributes(last) {
            item = last
            binding = saved
            condition = check.condition
            value = check.thenExpression
        } else {
            guard let guardNode = last.item.as(GuardStmtSyntax.self),
                  let fallback = guardNode.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
                  fallback.expression?.is(NilLiteralExprSyntax.self) == true,
                  let final = guardNode.conditions.last?.condition.as(ExprSyntax.self) else { return nil }
            condition = final
            value = result
            if guardNode.conditions.count == 2, let first = guardNode.conditions.first,
               let unwrapped = first.condition.as(OptionalBindingConditionSyntax.self),
               unwrapped.bindingSpecifier.tokenKind == .keyword(.let),
               let id = unwrapped.pattern.as(IdentifierPatternSyntax.self)?.identifier,
               let source = unwrapped.initializer?.value {
                item = last
                name = id
                query = source
                optional = false
                return
            }
            guard guardNode.conditions.count == 1, let previous = prior.dropLast().last,
                  let saved = Self.savedAttributes(previous) else { return nil }
            item = previous
            binding = saved
        }
        guard let id = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let source = binding.initializer?.value else { return nil }
        name = id
        query = source
        optional = true
    }

    private static func savedAttributes(_ item: CodeBlockItemSyntax) -> PatternBindingSyntax? {
        guard let decl = item.item.as(VariableDeclSyntax.self), decl.attributes.isEmpty, decl.modifiers.isEmpty,
              decl.bindingSpecifier.tokenKind == .keyword(.let), let binding = decl.bindings.onlyElement,
              binding.accessorBlock == nil else { return nil }
        return binding
    }
}

private extension ExprSyntax {
    var sizeOperand: ExprSyntax {
        var value = self
        while let tuple = value.as(TupleExprSyntax.self), let element = tuple.elements.onlyElement,
              element.label == nil, element.trailingComma == nil {
            value = element.expression
        }
        return value
    }
}
