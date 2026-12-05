import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A single throwing operation inside a standard Swift Testing or XCTest assertion.
struct ErrorAssertionSite {
    let assertion: TokenSyntax
    let broadError: TokenSyntax?
    let call: FunctionCallExprSyntax
    let operation: TokenSyntax

    init?(assertion: TokenSyntax, error: TokenSyntax?, expression: ExprSyntax) {
        guard let attempt = expression.as(TryExprSyntax.self), attempt.questionOrExclamationMark == nil,
              let call = (attempt.expression.as(AwaitExprSyntax.self)?.expression ?? attempt.expression)
                  .as(FunctionCallExprSyntax.self),
              call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty,
              let name = call.expectationName else { return nil }
        self.assertion = assertion
        broadError = error
        self.call = call
        operation = name
    }

    init?(expectation node: MacroExpansionExprSyntax) {
        guard ["expect", "require"].contains(node.macroName.text), node.isUnusedExpectation,
              node.additionalTrailingClosures.isEmpty, let first = node.arguments.first,
              first.label?.text == "throws",
              let error = first.expression.broadErrorToken,
              let closure = node.trailingClosure ?? node.arguments.last.flatMap({
                  $0.label?.text == "performing" ? $0.expression.as(ClosureExprSyntax.self) : nil
              }), let item = closure.statements.onlyElement,
              let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression
        else { return nil }
        self.init(assertion: node.macroName, error: error, expression: expression)
    }

    func matchesFramework(path: URL, arguments: [String]) -> Bool {
        if let broadError {
            let standard = broadError.refersToStandardLibrarySymbol(named: "Error", in: path,
                                                                    compilerArguments: arguments)
            let expected = assertion.text + "(throws:_:sourceLocation:performing:)"
            return standard && assertion.refersToSystemSymbol(named: expected, inModules: ["Testing"], in: path,
                                                              compilerArguments: arguments)
        }
        return assertion.refersToSystemSymbol(named: "XCTAssertThrowsError(_:_:file:line:_:)",
                                              inModules: ["XCTest"], in: path, compilerArguments: arguments)
    }

    func hasPlainInputs(file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        func immutable(_ token: TokenSyntax) -> Bool {
            token.refersToImmutableLocalValue(in: file, path: path, compilerArguments: arguments)
        }
        if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
            guard let token = member.base?.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
            if token.text != "self", !immutable(token) {
                let offset = ByteCount(token.positionAfterSkippingLeadingTrivia)
                let request = Request.cursorInfoWithoutSymbolGraph(file: path.filepath, offset: offset,
                                                                   arguments: arguments)
                let kind = (try? request.sendIfNotDisabled())?["key.kind"] as? String
                let prefixes = ["module", "struct", "enum", "class", "actor"]
                guard prefixes.contains(where: { kind == "source.lang.swift.ref." + $0 }) else { return false }
            }
        }
        return call.arguments.allSatisfy {
            let value = $0.expression
            if let ref = value.as(DeclReferenceExprSyntax.self) {
                return immutable(ref.baseName)
            }
            return value.is(IntegerLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) ||
                value.is(FloatLiteralExprSyntax.self) || value.is(NilLiteralExprSyntax.self) ||
                value.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
        }
    }

    func concreteError(file: SwiftLintFile, path: URL, arguments: [String]) -> String? {
        guard let (symbol, clause) = publicOperation(file: file, path: path, arguments: arguments),
              let error = clause.type?.as(IdentifierTypeSyntax.self), error.genericArgumentClause == nil,
              let usr = symbol.typeIdentifier(named: error.name.text), usr != "s:s5NeverO",
              let target = path.thrownSymbol(usr, arguments: arguments),
              ["source.lang.swift.decl.struct", "source.lang.swift.decl.enum"].contains(target.kind ?? "")
        else { return nil }
        return error.name.text
    }

    func publicOperation(
        file: SwiftLintFile, path: URL, arguments: [String]
    ) -> (ResolvedSymbolPath, ThrowsClauseSyntax)? {
        guard let symbol = ResolvedSymbolPath(at: operation, in: path, compilerArguments: arguments),
              symbol.isPublicAPI, (2...3).contains(symbol.components.count),
              let declaration = symbol.declarationText,
              let item = Parser.parse(source: declaration).statements.onlyElement,
              let function = item.item.as(FunctionDeclSyntax.self),
              let clause = function.signature.effectSpecifiers?.throwsClause else { return nil }
        if symbol.components.count == 3 {
            guard let owner = symbol.ownerIdentifier,
                  publicOwner(owner, name: symbol.components[1], file: file, path: path, arguments: arguments)
            else { return nil }
        }
        return (symbol, clause)
    }

    private func publicOwner(
        _ usr: String, name: String, file: SwiftLintFile, path: URL, arguments: [String]
    ) -> Bool {
        for token in file.syntaxTree.tokens(viewMode: .sourceAccurate) where Identifier(token)?.name == name {
            if let owner = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments),
               owner.preciseIdentifier == usr {
                return owner.isPublicAPI
            }
        }
        guard let nominal = path.thrownSymbol(usr, arguments: arguments),
              let declaration = nominal.value["key.fully_annotated_decl"] as? String,
              !declaration.contains("@_spi") else { return false }
        return ["public", "open"].contains {
            declaration.contains("<syntaxtype.keyword>" + $0 + "</syntaxtype.keyword>")
        }
    }
}

extension FunctionCallExprSyntax {
    var expectationName: TokenSyntax? {
        calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
            calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
    }
}

extension ExprSyntax {
    var broadErrorToken: TokenSyntax? {
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.baseName.text == "self",
              let base = member.base else { return nil }
        let tokens = Array(base.tokens(viewMode: .sourceAccurate))
        let forms = [
            ["Error"],
            ["Swift", ".", "Error"],
            ["(", "any", "Error", ")"],
            ["(", "any", "Swift", ".", "Error", ")"],
        ]
        return forms.contains(tokens.map(\.text)) ? tokens.first { $0.text == "Error" } : nil
    }
}

extension MacroExpansionExprSyntax {
    var isUnusedExpectation: Bool {
        var current = parent
        while current?.is(TryExprSyntax.self) == true || current?.is(AwaitExprSyntax.self) == true {
            current = current?.parent
        }
        guard let item = current?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self)
        else { return false }
        if list.last?.id != item.id {
            return true
        }
        guard let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self)
        else { return false }
        return function.signature.returnClause == nil
    }
}

private extension URL {
    func thrownSymbol(_ usr: String, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.cursorinfo"),
            "key.name": filepath,
            "key.sourcefile": filepath,
            "key.usr": usr,
            "key.compilerargs": arguments,
            "key.retrieve_symbol_graph": 0,
        ])
        guard let info = try? request.sendIfNotDisabled(), info["key.usr"] as? String == usr else { return nil }
        return SourceKittenDictionary(info)
    }
}
