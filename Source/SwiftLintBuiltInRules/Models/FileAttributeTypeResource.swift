import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Compare a single FileAttributeType and verify the corresponding URL resource predicate.
struct FileAttributeTypeResource {
    let attribute: String
    let resource: String

    func positions(in file: SwiftLintFile, compilerArguments: [String]) -> [AbsolutePosition] {
        guard let path = file.path, AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree
        else { return [] }
        let finder = AttributeVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        let candidates = finder.candidates.filter { $0.kind.text == attribute }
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

private struct AttributeComparison {
    let result: ExprSyntax
    let compared: AsExprSyntax
    let key: TokenSyntax
    let subscriptCall: SubscriptCallExprSyntax
    let kind: TokenSyntax
    let comparison: TokenSyntax
    let call: FunctionCallExprSyntax
    let method: TokenSyntax
    let manager: ExprSyntax
    let path: TokenSyntax
    let url: ExprSyntax
    let statement: CodeBlockItemSyntax
    let hasBinding: Bool
    let preservesError: Bool

    var resultType: String { preservesError ? "Swift.Optional<Swift.Bool>" : "Swift.Bool" }

    init?(_ result: ExprSyntax, in item: CodeBlockItemSyntax) {
        guard !result.hasError else { return nil }
        let outer = Self.unwrap(result)
        let optional = Self.tryOptional(outer)
        guard let check = (optional ?? outer).as(InfixOperatorExprSyntax.self),
              let equal = check.operator.as(BinaryOperatorExprSyntax.self)?.operator, equal.text == "==",
              let type = check.rightOperand.as(MemberAccessExprSyntax.self), type.base == nil else { return nil }
        var lhs = Self.unwrap(check.leftOperand)
        if let reference = lhs.as(DeclReferenceExprSyntax.self) {
            guard item.item.as(ReturnStmtSyntax.self)?.expression?.id == result.id,
                  let binding = item.precedingUnsharedConstant(named: reference.baseName) else { return nil }
            statement = binding.item
            lhs = Self.unwrap(binding.value)
            hasBinding = true
        } else {
            statement = item
            hasBinding = false
        }
        let inner = Self.tryOptional(lhs)
        // These are the two supported error contracts: suppress the attribute read or suppress the comparison.
        guard (inner == nil) != (optional == nil),
              let cast = Self.unwrap(inner ?? lhs).as(AsExprSyntax.self), cast.questionOrExclamationMark?.text == "?",
              let subscriptCall = cast.expression.as(SubscriptCallExprSyntax.self),
              subscriptCall.trailingClosure == nil,
              let field = subscriptCall.arguments.onlyElement, field.label == nil,
              let key = field.expression.as(MemberAccessExprSyntax.self), key.base == nil,
              key.declName.baseName.text == "type",
              let call = subscriptCall.calledExpression.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, let access = call.calledExpression.as(MemberAccessExprSyntax.self),
              let manager = access.base, access.declName.baseName.text == "attributesOfItem",
              let argument = call.arguments.onlyElement, argument.label?.text == "atPath",
              let fieldPath = argument.expression.as(MemberAccessExprSyntax.self),
              fieldPath.declName.baseName.text == "path", let url = fieldPath.base else { return nil }
        self.result = result
        compared = cast
        self.key = key.declName.baseName
        self.subscriptCall = subscriptCall
        kind = type.declName.baseName
        comparison = equal
        self.call = call
        method = access.declName.baseName
        self.manager = manager
        path = fieldPath.declName.baseName
        self.url = url
        preservesError = optional != nil
    }

    private static func unwrap(_ expression: ExprSyntax) -> ExprSyntax {
        var value = expression
        while let tuple = value.as(TupleExprSyntax.self), let field = tuple.elements.onlyElement,
              field.label == nil, field.trailingComma == nil {
            value = field.expression
        }
        return value
    }

    private static func tryOptional(_ expression: ExprSyntax) -> ExprSyntax? {
        guard let optional = expression.as(TryExprSyntax.self), optional.questionOrExclamationMark?.text == "?"
        else { return nil }
        return unwrap(optional.expression)
    }

    func resolves(file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes) -> Bool {
        let args = file.arguments
        let modules: Set<String> = ["Foundation.NSFileManager", "Foundation"]
        return types[result] == resultType && types[compared] == "Swift.Optional<Foundation.FileAttributeType>" &&
            file.isFreshFileURL(url, before: statement, constants: constants) &&
            file.isKnownManager(manager, constants: constants) &&
            file.isFoundation(method, owner: .manager, matching: { $0 == "attributesOfItem(atPath:)" }) &&
            file.isFoundation(path, owner: .url, matching: { $0 == "path" }) &&
            key.refersToSystemSymbol(named: "type", inModules: modules, in: file.path, compilerArguments: args) &&
            kind.refersToSystemSymbol(named: kind.text, inModules: modules, in: file.path, compilerArguments: args) &&
            comparison.refersToStandardLibrarySymbol(named: "==(_:_:)", in: file.path, compilerArguments: args) &&
            subscriptCall.leftSquare.refersToStandardLibrarySymbol(named: "subscript(_:)", in: file.path,
                                                                   compilerArguments: args)
    }

    func verify(resource: String, bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        let begin = (hasBinding ? Syntax(statement) : Syntax(result)).positionAfterSkippingLeadingTrivia
        let prefix = hasBinding ? "return " : ""
        let start = begin.utf8Offset + prefix.utf8.count
        let end = result.endPositionBeforeTrailingTrivia.utf8Offset
        let url = url.trimmedDescription
        let access = "\(url).resourceValues(forKeys: [.\(resource)Key]).\(resource)"
        let expression = preservesError ? "try? \(access) ?? false" : "(try? \(access)) == true"
        guard end <= bytes.count,
              let item = Parser.parse(source: expression).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let proposed = item.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(begin.utf8Offset..<end, with: (prefix + expression).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard revised[proposed] == resultType else { return false }
            let offset = start + (preservesError ? "try? " : "(try? ").utf8.count + url.utf8.count
            let tokens = proposed.tokens(viewMode: .sourceAccurate).filter {
                $0.positionAfterSkippingLeadingTrivia.utf8Offset >= offset
            }
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            let operation = preservesError ? "??" : "=="
            guard let read = tokens.first(where: { $0.text == "resourceValues" }),
                  symbols.isFoundation(read, owner: .url, matching: { $0 == "resourceValues(forKeys:)" }),
                  let key = tokens.first(where: { $0.text == resource + "Key" }),
                  let value = tokens.first(where: { $0.text == resource }),
                  let test = tokens.first(where: { $0.text == operation }) else { return false }
            return key.refersToSystemSymbol(named: key.text, inModules: ["Foundation.NSURL", "Foundation"],
                                            in: path, compilerArguments: args) &&
                value.refersToSystemSymbol(named: resource, inModules: ["Foundation", "FoundationEssentials"],
                                           in: path, compilerArguments: args) &&
                test.refersToStandardLibrarySymbol(named: "\(operation)(_:_:)", in: path, compilerArguments: args)
        }
    }
}

private final class AttributeVisitor: SyntaxVisitor {
    var candidates = [AttributeComparison]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
        record(node.bindings.onlyElement?.initializer?.value)
    }

    override func visitPost(_ node: ReturnStmtSyntax) { record(node.expression) }

    override func visitPost(_ node: ConditionElementSyntax) { record(node.condition.as(ExprSyntax.self)) }

    private func record(_ expression: ExprSyntax?) {
        guard let expression else { return }
        var ancestor = expression.parent
        while let node = ancestor {
            if let item = node.as(CodeBlockItemSyntax.self) {
                if let candidate = AttributeComparison(expression, in: item) {
                    candidates.append(candidate)
                }
                return
            }
            ancestor = node.parent
        }
    }
}
