import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A path-string operation that appends one component to an existing URL or FilePath.
struct PathComponentJoin {
    let expression: ExprSyntax
    let field: MemberAccessExprSyntax
    let base: ExprSyntax
    let piece: ExprSyntax
    let includesSlash: Bool
    let cocoaCast: TokenSyntax?
    let operations: [(TokenSyntax, String)]

    init?(
        _ expression: ExprSyntax,
        source: ExprSyntax,
        piece: ExprSyntax,
        includesSlash: Bool = false,
        cocoaCast: TokenSyntax? = nil,
        operations: [(TokenSyntax, String)]
    ) {
        guard let field = source.as(MemberAccessExprSyntax.self), let base = field.base,
              ["string", "path"].contains(field.declName.baseName.text) else { return nil }
        self.expression = expression
        self.field = field
        self.base = base
        self.piece = piece
        self.includesSlash = includesSlash
        self.cocoaCast = cocoaCast
        self.operations = operations
    }

    var isURL: Bool { field.declName.baseName.text == "path" }

    func child(in file: FoundationFileSymbols, constants: FileLocalConstants) -> (value: String, source: String)? {
        var visited = Set<Int>()
        guard let original = constants.value(of: piece, in: file.path, arguments: file.arguments, visited: &visited),
              let literal = original.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return nil }
        let value: String
        if includesSlash {
            guard piece.is(StringLiteralExprSyntax.self), literal.utf8.first == 47,
                  let child = String(bytes: literal.utf8.dropFirst(), encoding: .utf8) else { return nil }
            value = child
        } else {
            value = literal
        }
        let bytes = value.utf8
        guard !bytes.isEmpty, ![".", ".."].contains(value), !bytes.contains(0), !bytes.contains(47),
              !bytes.contains(92), !(bytes.count > 1 && bytes.dropFirst().first == 58) else { return nil }
        return (value, includesSlash ? String(reflecting: value) : piece.trimmedDescription)
    }

    func sourcePath(_ path: String, child: String) -> String {
        if cocoaCast != nil {
            // swiftlint:disable:next legacy_objc_type
            return (path as NSString).appendingPathComponent(child)
        }
        return path + "/" + child
    }

    func resolves(using file: FoundationFileSymbols, types: SourceKitExpressionTypes) -> Bool {
        guard types[expression] == "Swift.String", types[field] == "Swift.String", types[piece] == "Swift.String"
        else { return false }
        let path = file.path
        let args = file.arguments
        if let cocoaCast {
            guard ResolvedSymbolPath(at: cocoaCast, in: path, compilerArguments: args, requiringSystem: true)?
                .components == ["Foundation", "NSString"] else { return false }
        }
        guard operations.allSatisfy({ token, name in
            if name == "appendingPathComponent(_:)" {
                return ResolvedSymbolPath(at: token, in: path, compilerArguments: args, requiringSystem: true)?
                    .components == ["Foundation", "NSString", name]
            }
            return token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: args)
        }) else { return false }
        if isURL {
            return file.isFoundation(field.declName.baseName, owner: .url) { $0 == "path" }
        }
        let name = field.declName.baseName
        return ResolvedSymbolPath(at: name, in: path, compilerArguments: args, requiringSystem: true)?
            .components == ["System", "FilePath", "string"]
    }

    func absoluteSystemPath(
        using file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes
    ) -> String? {
        var visited = Set<Int>()
        guard let value = constants.value(of: base, in: file.path, arguments: file.arguments, visited: &visited),
              types[base] == "System.FilePath" else { return nil }
        let literal: StringLiteralExprSyntax
        if let direct = value.as(StringLiteralExprSyntax.self), types[direct] == "System.FilePath" {
            literal = direct
        } else {
            guard let call = value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let arg = call.arguments.onlyElement, arg.label == nil,
                  let string = arg.expression.as(StringLiteralExprSyntax.self),
                  call.isSystemPathInitializer(file, literal: types[string] == "System.FilePath") else { return nil }
            literal = string
        }
        guard let text = literal.representedLiteralValue, text.utf8.first == 47, !text.utf8.contains(0)
        else { return nil }
        let components = text.utf8.dropFirst().split(separator: 47, omittingEmptySubsequences: false)
        let canonical = components.allSatisfy { field in
            !field.isEmpty && !field.elementsEqual([46]) && !field.elementsEqual([46, 46])
        }
        return text == "/" || canonical ? text : nil
    }
}

extension FunctionCallExprSyntax {
    func isSystemPathInitializer(_ file: FoundationFileSymbols, literal: Bool) -> Bool {
        let type = calledExpression
        let spellings = ["FilePath", "System.FilePath", "FilePath.init", "System.FilePath.init"]
        guard spellings.contains(type.trimmedDescription),
              let name = type.lastToken(viewMode: .sourceAccurate),
              let constructor = try? Request.cursorInfoWithoutSymbolGraph(
                  file: file.path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia),
                  arguments: file.arguments
              ).sendIfNotDisabled() else { return false }
        let symbols: [[String: any SourceKitRepresentable]]
        if constructor["key.kind"]?.isEqualTo("source.lang.swift.ref.struct") == true {
            guard constructor["key.is_system"]?.isEqualTo(true) == true,
                  constructor["key.usr"] as? String == "s:6System8FilePathV" else { return false }
            symbols = constructor["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
            if literal, symbols.isEmpty {
                return true
            }
        } else {
            guard let owner = type.as(MemberAccessExprSyntax.self)?.base?.lastToken(viewMode: .sourceAccurate),
                  ResolvedSymbolPath(at: owner, in: file.path, compilerArguments: file.arguments,
                                     requiringSystem: true)?.components == ["System", "FilePath"] else { return false }
            symbols = [constructor]
        }
        return symbols.contains {
            $0["key.is_system"]?.isEqualTo(true) == true && $0["key.usr"] as? String == "s:6System8FilePathVyACSScfc"
        }
    }
}

final class PathComponentJoinVisitor: SyntaxVisitor {
    var candidates = [PathComponentJoin]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        guard !node.hasError, let plus = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              plus.text == "+" else { return }
        let candidate: PathComponentJoin?
        if let prefix = node.leftOperand.as(InfixOperatorExprSyntax.self),
           let first = prefix.operator.as(BinaryOperatorExprSyntax.self)?.operator, first.text == "+",
           prefix.rightOperand.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "/" {
            candidate = PathComponentJoin(ExprSyntax(node), source: prefix.leftOperand, piece: node.rightOperand,
                                          operations: [(first, "+(_:_:)"), (plus, "+(_:_:)")])
        } else {
            candidate = PathComponentJoin(ExprSyntax(node), source: node.leftOperand, piece: node.rightOperand,
                                          includesSlash: true, operations: [(plus, "+(_:_:)")])
        }
        if let candidate {
            candidates.append(candidate)
        }
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil, let arg = node.arguments.onlyElement,
              let method = node.calledExpression.as(MemberAccessExprSyntax.self) else { return }
        let token = method.declName.baseName
        let candidate: PathComponentJoin?
        if token.text == "joined", arg.label?.text == "separator",
           arg.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "/",
           let fields = method.base?.as(ArrayExprSyntax.self)?.elements, fields.count == 2,
           let first = fields.first, let last = fields.last {
            candidate = PathComponentJoin(ExprSyntax(node), source: first.expression, piece: last.expression,
                                          operations: [(token, "joined(separator:)")])
        } else {
            guard token.text == "appendingPathComponent", arg.label == nil,
                  let operand = method.base?.as(TupleExprSyntax.self)?.elements.onlyElement?.expression,
                  let cast = operand.as(AsExprSyntax.self),
                  cast.questionOrExclamationMark == nil, let type = cast.type.lastToken(viewMode: .sourceAccurate),
                  type.text == "NSString" else { return }
            candidate = PathComponentJoin(ExprSyntax(node), source: cast.expression, piece: arg.expression,
                                          cocoaCast: type, operations: [(token, "appendingPathComponent(_:)")])
        }
        if let candidate {
            candidates.append(candidate)
        }
    }
}
