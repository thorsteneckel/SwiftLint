import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct TypedErrorExpectationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "typed_error_expectation",
        name: "Typed Error Expectation",
        description: "Check the declared error type or expected case when testing a public typed-throws API",
        rationale: """
            An assertion that accepts any error can overlook the wrong case. A public throws(Failure)
            signature identifies a concrete contract for the test. Check that error type or the expected
            case, using a predicate for associated values. An open throws contract, specific expectation,
            error handler, inspected result, or throwing preparation stays outside this rule.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Testing
            public struct Failure: Error {}
            public func parse() throws {}
            func test() { #expect(throws: (any Error).self) { try parse() } }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Testing
            public enum Failure: Error { case invalid }
            public func parse() throws(Failure) { throw .invalid }
            func test() { #↓expect(throws: (any Error).self) { try parse() } }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.sites.compactMap { site in
            guard site.matchesFramework(path: path, arguments: compilerArguments),
                  site.hasPlainInputs(file: file, path: path, arguments: compilerArguments),
                  let error = site.concreteError(file: file, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Check `\(error)` or its expected case in this error assertion"
            let location = Location(file: file, position: site.assertion.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard ["expect", "require"].contains(node.macroName.text), node.isUnusedExpectation,
                  node.additionalTrailingClosures.isEmpty, let first = node.arguments.first,
                  first.label?.text == "throws",
                  let error = first.expression.broadErrorToken,
                  let closure = node.trailingClosure ?? node.arguments.last.flatMap({
                      $0.label?.text == "performing" ? $0.expression.as(ClosureExprSyntax.self) : nil
                  }), let item = closure.statements.onlyElement,
                  let expression = item.item.as(ExprSyntax.self) ?? item.item.as(ReturnStmtSyntax.self)?.expression,
                  let site = Site(assertion: node.macroName, error: error, expression: expression) else { return }
            sites.append(site)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.expectationName, name.text == "XCTAssertThrowsError",
                  node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
                  let argument = node.arguments.onlyElement, argument.label == nil,
                  let site = Site(assertion: name, error: nil, expression: argument.expression) else { return }
            sites.append(site)
        }
    }
}

private extension TypedErrorExpectationRule {
    struct Site {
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
                if let ref = value.as(DeclReferenceExprSyntax.self) { return immutable(ref.baseName) }
                return value.is(IntegerLiteralExprSyntax.self) || value.is(BooleanLiteralExprSyntax.self) ||
                    value.is(FloatLiteralExprSyntax.self) || value.is(NilLiteralExprSyntax.self) ||
                    value.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
            }
        }

        func concreteError(file: SwiftLintFile, path: URL, arguments: [String]) -> String? {
            guard let symbol = ResolvedSymbolPath(at: operation, in: path, compilerArguments: arguments),
                  symbol.isPublicAPI, (2...3).contains(symbol.components.count),
                  let declaration = symbol.declarationText,
                  let item = Parser.parse(source: declaration).statements.onlyElement,
                  let function = item.item.as(FunctionDeclSyntax.self),
                  let error = function.signature.effectSpecifiers?.throwsClause?.type?.as(IdentifierTypeSyntax.self),
                  error.genericArgumentClause == nil, let usr = symbol.typeIdentifier(named: error.name.text),
                  usr != "s:s5NeverO", let target = path.thrownSymbol(usr, arguments: arguments),
                  ["source.lang.swift.decl.struct", "source.lang.swift.decl.enum"].contains(target.kind ?? "")
            else { return nil }
            if symbol.components.count == 3 {
                guard let owner = symbol.ownerIdentifier,
                      publicOwner(owner, name: symbol.components[1], file: file, path: path, arguments: arguments)
                else { return nil }
            }
            return error.name.text
        }

        private func publicOwner(
            _ usr: String, name: String, file: SwiftLintFile, path: URL, arguments: [String]
        ) -> Bool {
            for token in file.syntaxTree.tokens(viewMode: .sourceAccurate) where Identifier(token)?.name == name {
                if let owner = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments),
                   owner.preciseIdentifier == usr { return owner.isPublicAPI }
            }
            guard let nominal = path.thrownSymbol(usr, arguments: arguments),
                  let declaration = nominal.value["key.fully_annotated_decl"] as? String,
                  !declaration.contains("@_spi") else { return false }
            return ["public", "open"].contains {
                declaration.contains("<syntaxtype.keyword>" + $0 + "</syntaxtype.keyword>")
            }
        }
    }
}

private extension FunctionCallExprSyntax {
    var expectationName: TokenSyntax? {
        calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
            calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
    }
}

private extension ExprSyntax {
    var broadErrorToken: TokenSyntax? {
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.baseName.text == "self",
              let base = member.base else { return nil }
        let tokens = Array(base.tokens(viewMode: .sourceAccurate))
        let forms = [
            ["Error"], ["Swift", ".", "Error"], ["(", "any", "Error", ")"], ["(", "any", "Swift", ".", "Error", ")"],
        ]
        return forms.contains(tokens.map(\.text)) ? tokens.first { $0.text == "Error" } : nil
    }
}

private extension MacroExpansionExprSyntax {
    var isUnusedExpectation: Bool {
        var current = parent
        while current?.is(TryExprSyntax.self) == true || current?.is(AwaitExprSyntax.self) == true {
            current = current?.parent
        }
        guard let item = current?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self)
        else { return false }
        if list.last?.id != item.id { return true }
        guard let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self)
        else { return false }
        return function.signature.returnClause == nil
    }
}

private extension URL {
    func thrownSymbol(_ usr: String, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.cursorinfo"), "key.name": filepath, "key.sourcefile": filepath,
            "key.usr": usr, "key.compilerargs": arguments, "key.retrieve_symbol_graph": 0,
        ])
        guard let info = try? request.sendIfNotDisabled(), info["key.usr"] as? String == usr else { return nil }
        return SourceKittenDictionary(info)
    }
}
