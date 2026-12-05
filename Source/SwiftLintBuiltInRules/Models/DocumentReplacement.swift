import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A document replacement using implicit policies, or an explicitly coordinated destructive replacement pair.
struct DocumentReplacement {
    let token: TokenSyntax
    let reason: String
    private let manager: ExprSyntax
    private let proposal: String
    private let start: Int
    private let end: Int
    private let prefix: String
    private let pair: CoordinatedReplacement?

    init?(_ call: FunctionCallExprSyntax) {
        guard !call.hasError, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              let owner = member.base else { return nil }
        if member.declName.baseName.text == "replaceItemAt" {
            let args = Array(call.arguments)
            guard args.count == 2 || args.count == 3, args[0].label == nil, args[1].label?.text == "withItemAt",
                  call.trailingClosure == nil else { return nil }
            let third = args.last?.label?.text
            guard args.count == 2 || third == "options" || third == "backupItemName" else { return nil }
            let backup = third == "backupItemName" ? args[2].expression.trimmedDescription : "nil"
            let options = third == "options" ? args[2].expression.trimmedDescription : "[]"
            let first = args[0].expression.trimmedDescription
            let second = args[1].expression.trimmedDescription
            manager = owner
            proposal = "\(owner.trimmedDescription).replaceItemAt(\(first), withItemAt: \(second), " +
                "backupItemName: \(backup), options: \(options))"
            let missing = ["backupItemName", "options"].filter { $0 != third }.joined(separator: " and ")
            reason = "Specify \(missing) to make the document's backup and metadata policy explicit"
            token = member.declName.baseName
            start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            end = call.endPositionBeforeTrailingTrivia.utf8Offset
            pair = nil
            prefix = ""
        } else if let pair = CoordinatedReplacement(call) {
            self.pair = pair
            manager = pair.manager
            token = pair.remove
            proposal = "\(manager.trimmedDescription).replaceItemAt(\(pair.document.text), withItemAt: " +
                "\(pair.source.trimmedDescription), backupItemName: nil, options: [])"
            reason = "Review replaceItemAt for this coordinated replacement and choose its metadata, " +
                "backup and failure behavior"
            start = pair.start
            end = pair.end
            prefix = "_ = try "
        } else {
            return nil
        }
    }

    private static let api = "replaceItemAt(_:withItemAt:backupItemName:options:)"

    func resolves(file: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes) -> Bool {
        if let pair {
            return pair.resolves(file, constants: constants)
        }
        let args = file.arguments
        let path = file.path
        return types[manager] == "Foundation.FileManager" &&
            token.refersToSystemSymbol(named: Self.api, inModules: ["Foundation"], in: path, compilerArguments: args)
    }

    func verify(bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        guard end <= bytes.count,
              let node = Parser.parse(source: proposal).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let call = node.detached.with(\.leadingTrivia, .spaces(start + prefix.utf8.count))
        guard let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: (prefix + proposal).utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let arguments = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: arguments) { path, args in
            SourceKitExpressionTypes(file: path, compilerArguments: args)[call] == "Swift.Optional<Foundation.URL>" &&
                method.refersToSystemSymbol(named: Self.api, inModules: ["Foundation"],
                                            in: path, compilerArguments: args)
        }
    }
}

private struct CoordinatedReplacement {
    let manager: ExprSyntax
    let document: TokenSyntax
    let source: TokenSyntax
    let remove: TokenSyntax
    let move: TokenSyntax
    let coordinator: TokenSyntax
    let option: TokenSyntax
    let parameter: TokenSyntax
    let destination: TokenSyntax
    let start: Int
    let end: Int

    init?(_ call: FunctionCallExprSyntax) {
        guard let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "coordinate",
              call.arguments.map({ $0.label?.text }) == ["writingItemAt", "options", "error"],
              let field = call.arguments.dropFirst().first?.expression.as(MemberAccessExprSyntax.self),
              field.base == nil, field.declName.baseName.text == "forReplacing", let closure = call.trailingClosure,
              case let .simpleInput(names)? = closure.signature?.parameterClause, let name = names.onlyElement?.name,
              let block = closure.statements.onlyElement?.item.as(DoStmtSyntax.self)?.body, block.statements.count == 2,
              let before = block.statements.first, let after = block.statements.last,
              let removal = Self.operation(before, name: "removeItem"),
              let addition = Self.operation(after, name: "moveItem"),
              removal.manager.trimmedDescription == addition.manager.trimmedDescription,
              let old = removal.call.arguments.onlyElement, old.label?.text == "at",
              let document = old.expression.as(DeclReferenceExprSyntax.self)?.baseName, document.text == name.text,
              addition.call.arguments.count == 2, let incoming = addition.call.arguments.first,
              incoming.label?.text == "at",
              let source = incoming.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              let output = addition.call.arguments.last, output.label?.text == "to",
              let destination = output.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              destination.text == name.text
        else { return nil }
        manager = removal.manager
        self.document = document
        self.destination = destination
        self.source = source
        remove = removal.method
        move = addition.method
        coordinator = member.declName.baseName
        option = field.declName.baseName
        parameter = name
        start = before.positionAfterSkippingLeadingTrivia.utf8Offset
        end = after.endPositionBeforeTrailingTrivia.utf8Offset
    }

    private static func operation(
        _ item: CodeBlockItemSyntax, name: String
    ) -> (call: FunctionCallExprSyntax, manager: ExprSyntax, method: TokenSyntax)? {
        guard let attempt = item.item.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = attempt.expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let member = call.calledExpression.as(MemberAccessExprSyntax.self), let manager = member.base,
              member.declName.baseName.text == name else { return nil }
        return (call, manager, member.declName.baseName)
    }

    func resolves(_ file: FoundationFileSymbols, constants: FileLocalConstants) -> Bool {
        let args = file.arguments
        let modules: Set<String> = ["Foundation.NSFileCoordinator", "Foundation"]
        let name = "coordinate(writingItemAt:options:error:byAccessor:)"
        let path = file.path
        guard coordinator.refersToSystemSymbol(named: name, inModules: modules, in: path, compilerArguments: args),
              option.refersToSystemSymbol(named: "forReplacing", inModules: modules, in: path, compilerArguments: args),
              file.isKnownManager(manager, constants: constants),
              file.isFoundation(remove, owner: .manager, matching: { $0 == "removeItem(at:)" }),
              file.isFoundation(move, owner: .manager, matching: { $0 == "moveItem(at:to:)" }) else { return false }
        guard let value = declaration(of: source, in: file), value.parent?.is(FunctionParameterSyntax.self) == true
        else { return false }
        return [document, destination].allSatisfy { token in
            declaration(of: token, in: file)?.positionAfterSkippingLeadingTrivia ==
                parameter.positionAfterSkippingLeadingTrivia
        }
    }

    private func declaration(of token: TokenSyntax, in file: FoundationFileSymbols) -> TokenSyntax? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia),
            arguments: file.arguments
        )
        guard let info = try? request.sendIfNotDisabled(),
              file.path.matchesSourceKitFilePath(info["key.filepath"] as? String),
              let offset = info["key.offset"] as? Int64 else { return nil }
        return token.root.token(at: AbsolutePosition(utf8Offset: Int(offset)))
    }
}
