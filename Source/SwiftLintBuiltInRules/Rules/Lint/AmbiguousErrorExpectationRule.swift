import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct AmbiguousErrorExpectationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "ambiguous_error_expectation",
        name: "Ambiguous Error Expectation",
        description: "Move throwing preparation before this broad error expectation",
        rationale: """
            An expectation that accepts any error can pass when preparation throws before the operation under test.
            The analyzer checks discarded Swift Testing expectations and XCTest assertions without an error handler.
            It follows straight-line statements and eager nested calls to resolved functions with an untyped throws
            clause. Specific error checks and error values inspected by the caller retain their existing structure.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Testing
            func prepare() -> Int { 1 }
            func use(_ value: Int) throws {}
            func test() { #expect(throws: (any Error).self) { try use(prepare()) } }
            """,
            """
            import Testing
            struct Failure: Error {}
            func load() throws -> Int { 1 }
            func use(_ value: Int) throws {}
            func test() { #expect(throws: Failure.self) { try use(load()) } }
            """,
            """
            import Testing
            func load() throws {}
            func test(_ flag: Bool) { #expect(throws: (any Error).self) { if flag { try load() } else { try load() } } }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Testing
            func prepare() throws -> Int { 1 }
            func use(_ value: Int) throws {}
            func test() {
                #expect(throws: (any Error).self) {
                    let value = try ↓prepare()
                    try use(value)
                }
            }
            """,
            """
            import Testing
            func load() throws -> Int { 1 }
            func save(_ value: Int) throws {}
            func test() { #expect(throws: (any Error).self) { try save(↓load()) } }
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
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: file.syntaxTree, handler: \.candidates)
        var signatures = [AbsolutePosition: Signature]()
        return candidates.compactMap { candidate in
            guard candidate.matchesFramework(in: path, arguments: compilerArguments) else { return nil }
            func signature(_ token: TokenSyntax) -> Signature? {
                let position = token.positionAfterSkippingLeadingTrivia
                if let cached = signatures[position] {
                    return cached
                }
                let result = Signature(token: token, path: path, arguments: compilerArguments)
                signatures[position] = result
                return result
            }
            let throwing = candidate.calls.filter { call in
                signature(call.name)?.canThrow == true && call.parents.allSatisfy { signature($0)?.eager == true }
            }
            guard throwing.count >= 2, let first = throwing.first else { return nil }
            let position = first.name.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private struct Signature {
        let canThrow: Bool
        let eager: Bool

        init?(token: TokenSyntax, path: URL, arguments: [String]) {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let symbol = try? request.sendIfNotDisabled(), let kind = symbol["key.kind"] as? String,
                  let text = symbol["key.typename"] as? String, !text.hasPrefix("<"),
                  let declaration = symbol["key.annotated_decl"] as? String else { return nil }
            var parser = Parser(text)
            guard var function = TypeSyntax.parse(from: &parser).as(FunctionTypeSyntax.self), !function.hasError
            else { return nil }
            switch kind {
            case "source.lang.swift.ref.function.free": break
            case "source.lang.swift.ref.function.method.instance", "source.lang.swift.ref.function.method.static",
                 "source.lang.swift.ref.function.method.class", "source.lang.swift.ref.function.constructor":
                guard let bound = function.returnClause.type.as(FunctionTypeSyntax.self) else { return nil }
                function = bound
            default: return nil
            }
            let clause = function.effectSpecifiers?.throwsClause
            canThrow = clause?.throwsSpecifier.tokenKind == .keyword(.throws) && clause?.type == nil &&
                !declaration.contains(" rethrows")
            eager = !function.parameters.tokens(viewMode: .sourceAccurate).contains { $0.text == "autoclosure" }
        }
    }

    private struct Call {
        let name: TokenSyntax
        let parents: [TokenSyntax]
    }

    private struct Candidate {
        let assertion: TokenSyntax
        let error: TokenSyntax?
        let calls: [Call]

        func matchesFramework(in path: URL, arguments: [String]) -> Bool {
            if let error {
                return error.refersToStandardLibrarySymbol(named: "Error", in: path, compilerArguments: arguments) &&
                    assertion.refersToSystemSymbol(
                        named: assertion.text + "(throws:_:sourceLocation:performing:)",
                        inModules: ["Testing"], in: path, compilerArguments: arguments
                    )
            }
            return assertion.refersToSystemSymbol(named: "XCTAssertThrowsError(_:_:file:line:_:)",
                                                  inModules: ["XCTest"], in: path, compilerArguments: arguments)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: MacroExpansionExprSyntax) {
            guard ["expect", "require"].contains(node.macroName.text), !node.hasError, node.isDiscarded,
                  node.additionalTrailingClosures.isEmpty, let first = node.arguments.first,
                  first.label?.text == "throws",
                  let error = first.expression.broadErrorType,
                  let body = node.trailingClosure ?? node.arguments.last.flatMap({
                      $0.label?.text == "performing" ? $0.expression.as(ClosureExprSyntax.self) : nil
                  }), let calls = straightLineCalls(body), calls.count >= 2 else { return }
            candidates.append(Candidate(assertion: node.macroName, error: error, calls: calls))
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let name = node.callee, name.text == "XCTAssertThrowsError",
                  node.trailingClosure == nil,
                  node.additionalTrailingClosures.isEmpty, let argument = node.arguments.onlyElement,
                  argument.label == nil
            else { return }
            let calls = calls(in: argument.expression, parents: [])
            if calls.count >= 2 {
                candidates.append(Candidate(assertion: name, error: nil, calls: calls))
            }
        }

        private func straightLineCalls(_ closure: ClosureExprSyntax) -> [Call]? {
            guard closure.signature == nil else { return nil }
            var found = [Call]()
            for item in closure.statements {
                if let returned = item.item.as(ReturnStmtSyntax.self) {
                    if let expression = returned.expression {
                        found += calls(in: expression, parents: [])
                    }
                    break
                }
                if let variable = item.item.as(VariableDeclSyntax.self), variable.attributes.isEmpty,
                   variable.modifiers.isEmpty, let binding = variable.bindings.onlyElement,
                   binding.accessorBlock == nil,
                   let value = binding.initializer?.value {
                    found += calls(in: value, parents: [])
                } else if let expression = item.item.as(ExprSyntax.self), expression.directCall != nil {
                    found += calls(in: expression, parents: [])
                } else {
                    return nil
                }
            }
            return found
        }

        private func calls(in expression: ExprSyntax, parents: [TokenSyntax], tried: Bool = false) -> [Call] {
            if let attempt = expression.as(TryExprSyntax.self) {
                guard attempt.questionOrExclamationMark == nil else { return [] }
                return calls(in: attempt.expression, parents: parents, tried: true)
            }
            if let suspension = expression.as(AwaitExprSyntax.self) {
                return calls(in: suspension.expression, parents: parents, tried: tried)
            }
            guard let direct = expression.as(FunctionCallExprSyntax.self), direct.trailingClosure == nil,
                  direct.additionalTrailingClosures.isEmpty else { return [] }
            if let closure = direct.calledExpression.as(ClosureExprSyntax.self),
               direct.arguments.isEmpty, parents.isEmpty {
                return straightLineCalls(closure) ?? []
            }
            guard let name = direct.callee else { return [] }
            let arguments = direct.arguments.flatMap {
                calls(in: $0.expression, parents: parents + [name], tried: tried)
            }
            return tried ? arguments + [Call(name: name, parents: parents)] : arguments
        }
    }
}

private extension ExprSyntax {
    var directCall: FunctionCallExprSyntax? {
        if let attempt = `as`(TryExprSyntax.self) {
            return attempt.questionOrExclamationMark == nil ? attempt.expression.directCall : nil
        }
        if let suspension = `as`(AwaitExprSyntax.self) {
            return suspension.expression.directCall
        }
        return `as`(FunctionCallExprSyntax.self)
    }

    var broadErrorType: TokenSyntax? {
        guard let member = `as`(MemberAccessExprSyntax.self), member.declName.baseName.text == "self",
              let base = member.base
        else { return nil }
        let tokens = Array(base.tokens(viewMode: .sourceAccurate))
        let spellings = tokens.map(\.text)
        let broadTypes = [
            ["Error"],
            ["Swift", ".", "Error"],
            ["(", "any", "Error", ")"],
            ["(", "any", "Swift", ".", "Error", ")"],
        ]
        guard broadTypes.contains(spellings) else { return nil }
        return tokens.first { $0.text == "Error" }
    }
}

private extension FunctionCallExprSyntax {
    var callee: TokenSyntax? {
        if let name = calledExpression.as(DeclReferenceExprSyntax.self) {
            return name.baseName
        }
        guard let member = calledExpression.as(MemberAccessExprSyntax.self),
              let base = member.base, !base.tokens(viewMode: .sourceAccurate).contains(where: { $0.text == "?" })
        else { return nil }
        return member.declName.baseName
    }
}

private extension MacroExpansionExprSyntax {
    var isDiscarded: Bool {
        var node = parent
        while node?.is(TryExprSyntax.self) == true || node?.is(AwaitExprSyntax.self) == true {
            node = node?.parent
        }
        guard let item = node?.as(CodeBlockItemSyntax.self), let list = item.parent?.as(CodeBlockItemListSyntax.self)
        else { return false }
        if list.last?.id != item.id {
            return true
        }
        guard let function = list.parent?.as(CodeBlockSyntax.self)?.parent?.as(FunctionDeclSyntax.self)
        else { return false }
        return function.signature.returnClause == nil
    }
}
