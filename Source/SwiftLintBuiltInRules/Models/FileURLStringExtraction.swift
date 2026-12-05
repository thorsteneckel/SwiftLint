import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A String extraction whose URL, operations, and proposed Foundation property can be resolved independently.
struct FileURLStringExtraction {
    enum Operation { case cocoaProperty, components, split }
    typealias Symbol = (TokenSyntax, [String])

    let expression: ExprSyntax
    let url: ExprSyntax
    let property: TokenSyntax
    let operation: Operation
    let symbols: [Symbol]

    static func cocoaProperty(_ node: MemberAccessExprSyntax, named name: String) -> Self? {
        guard !node.hasError, node.declName.baseName.text == name, let tuple = node.base?.as(TupleExprSyntax.self),
              let cast = tuple.elements.onlyElement?.expression.as(AsExprSyntax.self),
              cast.questionOrExclamationMark == nil, let type = cast.type.lastToken(viewMode: .sourceAccurate),
              type.text == "NSString", let path = cast.expression.as(MemberAccessExprSyntax.self), let url = path.base
        else { return nil }
        let symbols: [Symbol] = [
            (type, ["Foundation", "NSString"]),
            (node.declName.baseName, ["Foundation", "NSString", name]),
        ]
        return Self(expression: ExprSyntax(node), url: url, property: path.declName.baseName, operation: .cocoaProperty,
                    symbols: symbols)
    }

    static func emptyFallback(_ node: InfixOperatorExprSyntax) -> TokenSyntax? {
        guard !node.hasError, let coalesce = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              coalesce.text == "??", let fallback = node.rightOperand.as(StringLiteralExprSyntax.self),
              fallback.representedLiteralValue?.isEmpty == true else { return nil }
        return coalesce
    }

    static func lastSplitField(_ node: InfixOperatorExprSyntax, separator: String) -> Self? {
        guard let coalesce = emptyFallback(node) else { return nil }
        var required: [Symbol] = [(coalesce, ["Swift", "??(_:_:)"])]
        var source = node.leftOperand
        let operation: Operation
        if let map = source.as(FunctionCallExprSyntax.self) {
            guard map.trailingClosure == nil, let access = map.calledExpression.as(MemberAccessExprSyntax.self),
                  access.declName.baseName.text == "map", let base = access.base,
                  let convert = map.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self),
                  convert.declName.baseName.text == "init",
                  let type = convert.base?.lastToken(viewMode: .sourceAccurate),
                  type.text == "String", convert.base?.trimmedDescription == "String" ||
                  convert.base?.trimmedDescription == "Swift.String" else { return nil }
            required.append((access.declName.baseName, ["Swift", "Optional", "map(_:)"]))
            required.append((type, ["Swift", "String"]))
            required.append((convert.declName.baseName, ["Swift", "String", "init(_:)"]))
            operation = .split
            source = base
        } else {
            operation = .components
        }
        guard let last = source.as(MemberAccessExprSyntax.self), last.declName.baseName.text == "last",
              let call = last.base?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let arg = call.arguments.onlyElement,
              arg.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == separator,
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              let path = method.base?.as(MemberAccessExprSyntax.self), let url = path.base else { return nil }
        required.append((last.declName.baseName, ["Swift", "Array", "last"]))
        switch operation {
        case .components:
            guard method.declName.baseName.text == "components", arg.label?.text == "separatedBy" else { return nil }
            required.append((method.declName.baseName, ["Foundation", "StringProtocol", "components(separatedBy:)"]))
        case .split:
            guard method.declName.baseName.text == "split", arg.label?.text == "separator" else { return nil }
            let split = "split(separator:maxSplits:omittingEmptySubsequences:)"
            required.append((method.declName.baseName, ["Swift", "String", split]))
        case .cocoaProperty: return nil
        }
        return Self(expression: ExprSyntax(node), url: url, property: path.declName.baseName, operation: operation,
                    symbols: required)
    }

    func resolvesOriginal(using file: FoundationFileSymbols) -> Bool {
        guard file.isFoundation(property, owner: .url, matching: { $0 == property.text }) else { return false }
        return symbols.allSatisfy { token, names in
            ResolvedSymbolPath(at: token, in: file.path, compilerArguments: file.arguments,
                               requiringSystem: true)?.components == names
        }
    }

    /// Retain the last path component of a proven local file URL without looking at the analyzer's working directory.
    func representativeFileURL(using file: FoundationFileSymbols, constants: FileLocalConstants) -> URL? {
        guard file.isLocalURL(url, constants: constants) else { return nil }
        var visited = Set<Int>()
        guard let source = constants.value(of: url, in: file.path, arguments: file.arguments, visited: &visited),
              let argument = source.as(FunctionCallExprSyntax.self)?.arguments.first else { return nil }
        var pathBindings = Set<Int>()
        let value = constants.value(of: argument.expression, in: file.path, arguments: file.arguments,
                                    visited: &pathBindings)
        guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return nil }
        if let component = text.utf8.split(separator: 47).last,
           let name = String(bytes: component, encoding: .utf8), name != ".", name != ".." {
            return URL(fileURLWithPath: "/" + name, isDirectory: false)
        }
        guard !text.isEmpty, text.utf8.allSatisfy({ $0 == 47 }),
              ["filePath", "fileURLWithPath"].contains(argument.label?.text) else { return nil }
        return URL(fileURLWithPath: "/", isDirectory: true)
    }

    func resolvesProperty(_ name: String, bytes: [UInt8], path: URL, args: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let text = "(" + url.trimmedDescription + ")." + name
        guard end <= bytes.count,
              let property = Parser.parse(source: text).statements.onlyElement?.item.as(MemberAccessExprSyntax.self)
        else { return false }
        let proposed = property.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, arguments in
            let types = SourceKitExpressionTypes(file: file, compilerArguments: arguments)
            return types[proposed] == "Swift.String" && FoundationFileSymbols(path: file, arguments: arguments)
                .isFoundation(proposed.declName.baseName, owner: .url) { $0 == name }
        }
    }
}
