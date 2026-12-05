import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A full-size readlink buffer decoded with Foundation's filesystem representation and an explicit nil error result.
struct SymbolicLinkReader {
    let path: ExprSyntax
    let read: TokenSyntax
    let start: Int
    let end: Int
    let buffer: FunctionCallExprSyntax
    let readCall: FunctionCallExprSyntax
    let conversion: FunctionCallExprSyntax
    let integer: TokenSyntax
    let limit: TokenSyntax
    let swiftSymbols: [(TokenSyntax, String)]
    let pathCheck: [TokenSyntax]

    init?(_ function: FunctionDeclSyntax) {
        guard let block = function.body, [4, 5].contains(block.statements.count),
              let returnType = function.signature.returnClause?.type.as(OptionalTypeSyntax.self),
              let result = returnType.wrappedType.as(IdentifierTypeSyntax.self)?.name, result.text == "String"
        else { return nil }
        let items = Array(block.statements.suffix(4))
        guard let storage = Self.binding(items[0], kind: .var),
              let name = storage.call.calledExpression.as(ArrayExprSyntax.self)?.elements.onlyElement?.expression
                .as(DeclReferenceExprSyntax.self)?.baseName, ["CChar", "Int8"].contains(name.text),
              storage.call.arguments.map({ $0.label?.text }) == ["repeating", "count"],
              let zero = storage.call.arguments.first,
              zero.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
              let initLabel = zero.label,
              let size = storage.call.arguments.last?.expression.as(FunctionCallExprSyntax.self),
              let integer = size.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName, integer.text == "Int",
              let argument = size.arguments.onlyElement, argument.label == nil,
              let limit = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName, limit.text == "PATH_MAX",
              let saved = Self.binding(items[1], kind: .let),
              let read = saved.call.calledExpression.lastToken(viewMode: .sourceAccurate),
              read.text == "readlink", saved.call.arguments.count == 3,
              saved.call.arguments.allSatisfy({ $0.label == nil }),
              let path = saved.call.arguments.first?.expression,
              let pointer = saved.call.arguments.dropFirst().first?.expression.as(InOutExprSyntax.self),
              pointer.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == storage.name.text,
              let capacity = saved.call.arguments.last?.expression.as(MemberAccessExprSyntax.self),
              capacity.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == storage.name.text,
              capacity.declName.baseName.text == "count",
              let checks = Self.success(items[2], count: saved.name.text, buffer: storage.name.text),
              let conversion = items[3].item.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self),
              Self.decodes(conversion, buffer: storage.name.text, count: saved.name.text)
        else { return nil }
        if block.statements.count == 5 {
            guard let ref = path.as(DeclReferenceExprSyntax.self),
                  let parameter = function.signature.parameterClause.parameters.onlyElement,
                  (parameter.secondName ?? parameter.firstName).text == ref.baseName.text,
                  parameter.attributes.isEmpty, parameter.type.is(IdentifierTypeSyntax.self),
                  let guardItem = block.statements.first,
                  let check = Self.nulGuard(guardItem, name: ref.baseName.text) else { return nil }
            pathCheck = check
        } else {
            guard let text = path.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  !text.isEmpty, !text.utf8.contains(0) else { return nil }
            pathCheck = []
        }
        self.path = path
        self.read = read
        self.integer = integer
        self.limit = limit
        buffer = storage.call
        readCall = saved.call
        self.conversion = conversion
        start = items[0].positionAfterSkippingLeadingTrivia.utf8Offset
        end = items[3].endPositionBeforeTrailingTrivia.utf8Offset
        swiftSymbols = [
            (result, "String"),
            (name, name.text),
            (initLabel, "init(repeating:count:)"),
            (capacity.declName.baseName, "count"),
        ] + checks
    }

    private static func binding(
        _ item: CodeBlockItemSyntax, kind: Keyword
    ) -> (name: TokenSyntax, call: FunctionCallExprSyntax)? {
        guard let binding = item.item.as(VariableDeclSyntax.self), binding.bindingSpecifier.tokenKind == .keyword(kind),
              binding.modifiers.isEmpty, binding.attributes.isEmpty, let value = binding.bindings.onlyElement,
              value.accessorBlock == nil, value.typeAnnotation == nil,
              let name = value.pattern.as(IdentifierPatternSyntax.self)?.identifier,
              let call = value.initializer?.value.as(FunctionCallExprSyntax.self), call.trailingClosure == nil
        else { return nil }
        return (name, call)
    }

    private static func checkedConditions(_ item: CodeBlockItemSyntax) -> ConditionElementListSyntax? {
        guard let check = item.item.as(GuardStmtSyntax.self),
              let result = check.body.statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              result.expression?.is(NilLiteralExprSyntax.self) == true
        else { return nil }
        return check.conditions
    }

    private static func success(
        _ item: CodeBlockItemSyntax, count: String, buffer: String
    ) -> [(TokenSyntax, String)]? {
        guard let checks = checkedConditions(item), (1...2).contains(checks.count),
              let first = checks.first?.condition.as(InfixOperatorExprSyntax.self),
              first.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == count,
              first.rightOperand.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
              let nonnegative = first.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              nonnegative.text == ">=" else { return nil }
        var result = [(nonnegative, "\(nonnegative.text)(_:_:)")]
        if checks.count == 2 {
            guard let last = checks.last?.condition.as(InfixOperatorExprSyntax.self),
                  last.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text == count,
                  let smaller = last.operator.as(BinaryOperatorExprSyntax.self)?.operator, smaller.text == "<",
                  let capacity = last.rightOperand.as(MemberAccessExprSyntax.self),
                  capacity.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == buffer,
                  capacity.declName.baseName.text == "count" else { return nil }
            result += [(smaller, "<(_:_:)"), (capacity.declName.baseName, "count")]
        }
        return result
    }

    private static func nulGuard(_ item: CodeBlockItemSyntax, name: String) -> [TokenSyntax]? {
        guard let not = checkedConditions(item)?.onlyElement?.condition.as(PrefixOperatorExprSyntax.self),
              not.operator.text == "!", let call = not.expression.as(FunctionCallExprSyntax.self),
              let zero = call.arguments.onlyElement, zero.label == nil,
              zero.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
              let contains = call.calledExpression.as(MemberAccessExprSyntax.self),
              contains.declName.baseName.text == "contains",
              let view = contains.base?.as(MemberAccessExprSyntax.self), view.declName.baseName.text == "utf8",
              view.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == name else { return nil }
        return [not.operator, contains.declName.baseName, view.declName.baseName]
    }

    private static func decodes(_ call: FunctionCallExprSyntax, buffer: String, count: String) -> Bool {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "string",
              let manager = member.base?.as(MemberAccessExprSyntax.self), manager.declName.baseName.text == "default",
              manager.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "FileManager",
              call.arguments.map({ $0.label?.text }) == ["withFileSystemRepresentation", "length"],
              call.arguments.first?.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == buffer,
              call.arguments.last?.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == count
        else { return false }
        return true
    }

    func resolves(in file: URL, arguments: [String], types: SourceKitExpressionTypes) -> Bool {
        func foundation(_ token: TokenSyntax, _ name: String) -> Bool {
            token.refersToSystemSymbol(named: name, inModules: Self.foundation, in: file, compilerArguments: arguments)
        }
        guard types[path] == "Swift.String", types[buffer] == "Swift.Array<Swift.Int8>",
              types[readCall] == "Swift.Int", types[conversion] == "Swift.String",
              let member = conversion.calledExpression.as(MemberAccessExprSyntax.self),
              let manager = member.base?.as(MemberAccessExprSyntax.self),
              let owner = manager.base?.as(DeclReferenceExprSyntax.self)?.baseName,
              foundation(owner, "FileManager"), foundation(manager.declName.baseName, "default"),
              foundation(member.declName.baseName, "string(withFileSystemRepresentation:length:)"),
              Self.hasUSR(read, "c:@F@readlink", in: file, arguments: arguments),
              Self.hasUSR(limit, "c:@macro@PATH_MAX", in: file, arguments: arguments),
              Self.hasUSR(integer, "s:Si", in: file, arguments: arguments, integerConversion: true)
        else { return false }
        let checked = swiftSymbols + Array(zip(pathCheck, ["!(_:)", "contains(_:)", "utf8"]))
        return checked.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: file, compilerArguments: arguments)
        }
    }

    private static let foundation: Set<String> = ["Foundation.NSFileManager", "Foundation"]

    private static func hasUSR(
        _ token: TokenSyntax, _ usr: String, in file: URL, arguments: [String], integerConversion: Bool = false
    ) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
              info["key.usr"]?.isEqualTo(usr) == true else { return false }
        guard integerConversion else { return true }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]]
        return secondary?.contains { symbol in
            symbol["key.name"]?.isEqualTo("init(_:)") == true && symbol["key.is_system"]?.isEqualTo(true) == true &&
                symbol["key.modulename"]?.isEqualTo("Swift") == true
        } == true
    }

    func verify(bytes: [UInt8], file: URL, arguments: [String]) -> Bool {
        let source = "return try? FileManager.default.destinationOfSymbolicLink(atPath: \(path.trimmedDescription))"
        guard end <= bytes.count,
              let parsed = Parser.parse(source: source).statements.onlyElement?.item.as(ReturnStmtSyntax.self),
              let result = parsed.detached.with(\.leadingTrivia, .spaces(start)).expression?.as(TryExprSyntax.self),
              let call = result.expression.as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: source.utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(text, replacing: file, compilerArguments: arguments) { path, args in
            SourceKitExpressionTypes(file: path, compilerArguments: args)[result] == "Swift.Optional<Swift.String>" &&
                method.refersToSystemSymbol(named: "destinationOfSymbolicLink(atPath:)", inModules: Self.foundation,
                                            in: path, compilerArguments: args)
        }
    }
}
