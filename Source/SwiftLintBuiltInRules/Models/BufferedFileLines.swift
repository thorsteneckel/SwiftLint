import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A full pass over one Foundation line sequence whose array has a single scalar result.
struct BufferedFileLines {
    let source: MemberAccessExprSyntax
    let result: MemberAccessExprSyntax
    let append: MemberAccessExprSyntax
    let initial: ExprSyntax
    let reduction: TokenSyntax?
    let start: AbsolutePosition
    let anchor: CodeBlockItemSyntax?
    let aggregate: Aggregate

    enum Aggregate: String {
        case count, isEmpty, first, last

        var type: String {
            switch self {
            case .count: "Swift.Int"
            case .isEmpty: "Swift.Bool"
            case .first, .last: "Swift.Optional<Swift.String>"
            }
        }

        var operation: String {
            switch self {
            case .count: "reduce(0) { count, _ in count + 1 }"
            case .isEmpty: "reduce(true) { _, _ in false }"
            case .first: "reduce(nil as Swift.String?) { first, line in first ?? line }"
            case .last: "reduce(nil as Swift.String?) { _, line in line }"
            }
        }
    }

    init?(loopIn body: CodeBlockSyntax) {
        let tail = Array(body.statements.suffix(3))
        guard tail.count == 3, let declaration = tail[0].item.as(VariableDeclSyntax.self),
              declaration.bindingSpecifier.tokenKind == .keyword(.var), declaration.attributes.isEmpty,
              declaration.modifiers.isEmpty, let binding = declaration.bindings.onlyElement,
              binding.accessorBlock == nil,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let initial = binding.initializer?.value, let loop = tail[1].item.as(ForStmtSyntax.self),
              loop.tryKeyword != nil, loop.awaitKeyword != nil, loop.caseKeyword == nil, loop.whereClause == nil,
              let label = loop.pattern.as(IdentifierPatternSyntax.self)?.identifier.text,
              let source = loop.sequence.as(MemberAccessExprSyntax.self), source.declName.baseName.text == "lines",
              let append = Self.append(in: loop.body.statements, to: name, element: label),
              let result = tail[2].item.as(ReturnStmtSyntax.self)?.expression?.as(MemberAccessExprSyntax.self),
              result.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name,
              let aggregate = Aggregate(rawValue: result.declName.baseName.text) else { return nil }
        self.source = source
        self.result = result
        self.append = append
        self.initial = initial
        self.aggregate = aggregate
        anchor = tail[0]
        start = declaration.positionAfterSkippingLeadingTrivia
        reduction = nil
    }

    init?(reductionResult result: MemberAccessExprSyntax) {
        guard let aggregate = Aggregate(rawValue: result.declName.baseName.text),
              let call = result.base?.as(FunctionCallExprSyntax.self), let collect = call.trailingClosure,
              collect.signature == nil, call.additionalTrailingClosures.isEmpty, let arg = call.arguments.onlyElement,
              arg.label?.text == "into", let reduce = call.calledExpression.as(MemberAccessExprSyntax.self),
              reduce.declName.baseName.text == "reduce", let source = reduce.base?.as(MemberAccessExprSyntax.self),
              source.declName.baseName.text == "lines", let append = Self.append(in: collect.statements, to: "$0",
                                                                                 element: "$1") else { return nil }
        self.source = source
        self.result = result
        self.append = append
        self.aggregate = aggregate
        initial = arg.expression
        reduction = reduce.declName.baseName
        start = result.positionAfterSkippingLeadingTrivia
        anchor = sequence(first: Syntax(result), next: \.parent).first { $0.is(CodeBlockItemSyntax.self) }
            .flatMap { $0.as(CodeBlockItemSyntax.self) }
    }

    private static func append(
        in body: CodeBlockItemListSyntax, to buffer: String, element: String
    ) -> MemberAccessExprSyntax? {
        guard let call = body.onlyElement?.item.as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, let arg = call.arguments.onlyElement, arg.label == nil,
              arg.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == element,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "append",
              member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == buffer else { return nil }
        return member
    }

    func matches(
        symbols: FoundationFileSymbols,
        constants: FileLocalConstants,
        types: SourceKitExpressionTypes,
        buffers: Set<AbsolutePosition>,
        bytes: [UInt8]
    ) -> Bool {
        guard let url = source.base, let buffer = result.base, let storage = append.base,
              !result.hasError, types[url] == "Foundation.URL",
              types[source] == "Foundation.AsyncLineSequence<Foundation.URL.AsyncBytes>",
              types[result] == aggregate.type, types[buffer] == "Swift.Array<Swift.String>",
              types[storage] == "Swift.Array<Swift.String>",
              buffers.contains(initial.positionAfterSkippingLeadingTrivia),
              Self.emptyInitializer(initial), symbols.isFoundation(source.declName.baseName, owner: .url, matching: {
                  $0 == "lines"
              }), symbols.isLocalURL(url, constants: constants) || isGuarded(url, symbols: symbols)
        else { return false }
        let path = symbols.path
        let args = symbols.arguments
        guard append.declName.baseName.refersToStandardLibrarySymbol(
            named: "append(_:)", in: path, compilerArguments: args
        ), result.declName.baseName.refersToStandardLibrarySymbol(
            named: aggregate.rawValue, in: path, compilerArguments: args
        ) else { return false }
        if let reduction, !reduction.refersToSystemSymbol(
            named: "reduce(into:_:)", inModules: ["Swift", "_Concurrency"], in: path, compilerArguments: args
        ) {
            return false
        }
        return verifies(symbols: symbols, bytes: bytes)
    }

    private static func emptyInitializer(_ expression: ExprSyntax) -> Bool {
        if let literal = expression.as(ArrayExprSyntax.self) {
            return literal.elements.isEmpty
        }
        guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
              call.trailingClosure == nil,
              let type = call.calledExpression.as(ArrayExprSyntax.self), type.elements.count == 1 else { return false }
        return true
    }

    static func emptyArrayPositions(in file: SwiftLintFile, path: URL, arguments: [String]) -> Set<AbsolutePosition> {
        let request = Request.index(file: path.filepath, arguments: arguments)
        guard let response = try? request.sendIfNotDisabled() else { return [] }
        let constructors = ["s:S2ayxGycfc", "s:Sa12arrayLiteralSayxGxd_tcfc"]
        return Set(SourceKittenDictionary(response).traverseEntitiesDepthFirst { _, entity in
            guard entity.kind == "source.lang.swift.ref.function.constructor",
                  let usr = entity.value["key.usr"] as? String, constructors.contains(usr),
                  let line = entity.line, let column = entity.column else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }

    private func isGuarded(_ url: ExprSyntax, symbols: FoundationFileSymbols) -> Bool {
        guard let name = url.as(DeclReferenceExprSyntax.self)?.baseName.text, let anchor,
              let list = anchor.parent?.as(CodeBlockItemListSyntax.self),
              let function = list.parent?.parent?.as(FunctionDeclSyntax.self),
              function.signature.parameterClause.parameters.contains(where: {
                  ($0.secondName ?? $0.firstName).text == name && $0.attributes.isEmpty && $0.modifiers.isEmpty &&
                      ($0.type.is(IdentifierTypeSyntax.self) || $0.type.is(MemberTypeSyntax.self))
              }), let check = list.prefix(while: { $0.id != anchor.id }).onlyElement?.item.as(GuardStmtSyntax.self),
              let field = check.conditions.onlyElement?.condition.as(MemberAccessExprSyntax.self),
              field.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name else { return false }
        return symbols.isFoundation(field.declName.baseName, owner: .url) { $0 == "isFileURL" }
    }

    private func verifies(symbols: FoundationFileSymbols, bytes: [UInt8]) -> Bool {
        let isLoop = reduction == nil
        let prefix = isLoop ? "return try await " : ""
        let projected = "\(source.trimmedDescription).\(aggregate.operation)"
        let end = result.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= bytes.count,
              let bare = Parser.parse(source: projected).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let call = bare.detached.with(\.leadingTrivia, .spaces(start.utf8Offset + prefix.utf8.count))
        guard let reduce = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start.utf8Offset..<end, with: (prefix + projected).utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(
            text, replacing: symbols.path, compilerArguments: symbols.arguments
        ) { path, args in
            let types = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard types[call] == aggregate.type, reduce.refersToSystemSymbol(
                named: "reduce(_:_:)", inModules: ["Swift", "_Concurrency"], in: path, compilerArguments: args
            ) else { return false }
            let operators = [Aggregate.count: ("+", "+(_:_:)"), .first: ("??", "??(_:_:)")]
            guard let (token, name) = operators[aggregate] else { return true }
            return call.trailingClosure?.tokens(viewMode: .sourceAccurate).first { $0.text == token }?
                .refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: args) == true
        }
    }
}
