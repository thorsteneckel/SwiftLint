import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RestrictedCatchScopeRule: AnalyzerRule {
    var configuration = RestrictedCatchScopeConfiguration()

    private static var readerPolicy: [String: any Sendable] {
        let handlers: [[String: any Sendable]] = [
            ["function": "main.work()", "error_types": ["main.ReadError"]],
        ]
        return ["handlers": handlers]
    }

    static let description = RuleDescription(
        identifier: "restricted_catch_scope",
        name: "Restricted Catch Scope",
        description: "Handle only the expected error types inside a project-designated handler",
        rationale: """
            Configure `handlers` with a qualified `function` and its `error_types`, for example
            `App.Reader.load()` and `App.ReadError`. The analyzer checks broad catch patterns inside that
            function when the compiler infers an open `any Error` domain. Unconfigured API boundaries
            may handle or log every error. A do block that can throw only a concrete error type is already narrow.

            Catch the expected type explicitly, or guard its type and rethrow the original error on mismatch.
            A final catch can propagate the same error. Bridging to NSError can change its type.
            Empty catch bodies are covered separately by `empty_catch_handler`.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            enum ReadError: Error { case missing }
            func read() throws {}
            func work() throws { do { try read() } catch { throw error } }
            """.asExample(configuration: Self.readerPolicy),
        ]),
        triggeringExamples: #examples([
            """
            enum ReadError: Error { case missing }
            func read() throws {}
            func work() { do { try read() } ↓catch { print(error) } }
            """.asExample(configuration: Self.readerPolicy),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let policies = Dictionary(grouping: configuration.handlers, by: \.function)
        guard !policies.isEmpty, let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let context = CatchDomainContext(path: path, arguments: compilerArguments)
        return visitor.clauses.compactMap { clause in
            guard let owner = context.enclosingFunction(clause), let policy = policies[owner],
                  let binding = context.broadBinding(clause), !clause.body.statements.isEmpty,
                  !context.propagates(clause.body, binding: binding),
                  !context.narrows(clause.body, binding: binding, accepted: Set(policy.flatMap(\.types))),
                  context.hasOpenDomain(clause, binding: binding, contents: file.contents) else { return nil }
            let location = Location(file: file, position: clause.catchKeyword.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var clauses = [CatchClauseSyntax]()

        override func visitPost(_ node: CatchClauseSyntax) {
            if !node.hasError {
                clauses.append(node)
            }
        }
    }
}

private struct CatchDomainContext {
    struct Binding {
        let name: String
        let offset: Int?
        let mutable: Bool
        var preservesIdentity = true
    }

    let path: URL
    let arguments: [String]

    private func symbol(_ token: TokenSyntax) -> ResolvedSymbolPath? {
        ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)
    }

    func enclosingFunction(_ clause: CatchClauseSyntax) -> String? {
        var ancestor = Syntax(clause).parent
        while let node = ancestor {
            if let function = node.as(FunctionDeclSyntax.self) {
                return symbol(function.name)?.components.joined(separator: ".")
            }
            if node.is(ClosureExprSyntax.self) || node.is(AccessorDeclSyntax.self) {
                return nil
            }
            ancestor = node.parent
        }
        return nil
    }

    func broadBinding(_ clause: CatchClauseSyntax) -> Binding? {
        if clause.catchItems.isEmpty {
            return Binding(name: "error", offset: clause.body.leftBrace.positionAfterSkippingLeadingTrivia.utf8Offset,
                           mutable: false)
        }
        guard let item = clause.catchItems.onlyElement, item.whereClause == nil, let pattern = item.pattern
        else { return nil }
        let tokens = Array(pattern.tokens(viewMode: .sourceAccurate))
        if tokens.map(\.text) == ["_"] {
            return Binding(name: "__swiftlintCaught", offset: nil, mutable: false)
        }
        var preservesIdentity = true
        if let cast = tokens.firstIndex(where: { ["as", "is"].contains($0.text) }) {
            guard let identity = identityAfterCast(tokens[(cast + 1)...]) else { return nil }
            preservesIdentity = identity == .swiftError
            if cast == 0 {
                return Binding(name: "__swiftlintCaught", offset: nil, mutable: false)
            }
        }
        guard let first = tokens.first, ["let", "var"].contains(first.text),
              let identifier = tokens.dropFirst().first, identifier.parent?.is(IdentifierPatternSyntax.self) == true
        else { return nil }
        let isSimple = tokens.count == 2 || tokens.dropFirst(2).first?.text == "as"
        guard isSimple else { return nil }
        return Binding(name: identifier.text, offset: identifier.positionAfterSkippingLeadingTrivia.utf8Offset,
                       mutable: first.text == "var", preservesIdentity: preservesIdentity)
    }

    private enum ErrorRepresentation { case swiftError, nsError }

    private func identityAfterCast(_ type: ArraySlice<TokenSyntax>) -> ErrorRepresentation? {
        let spelling = type.map(\.text).joined()
        guard let last = type.last, let target = symbol(last) else { return nil }
        if target.preciseIdentifier == "s:s5ErrorP",
           ["Error", "Swift.Error", "anyError", "anySwift.Error"].contains(spelling) {
            return .swiftError
        }
        guard target.preciseIdentifier == "c:objc(cs)NSError", target.components == ["Foundation", "NSError"],
              ["NSError", "Foundation.NSError"].contains(spelling) else { return nil }
        return .nsError
    }

    private func original(_ expression: ExprSyntax, binding: Binding) -> Bool {
        guard let offset = binding.offset, let name = expression.as(DeclReferenceExprSyntax.self)?.baseName,
              name.text == binding.name else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        return path.matchesSourceKitFilePath(info["key.filepath"] as? String) &&
            info["key.offset"] as? Int64 == Int64(offset)
    }

    func propagates(_ block: CodeBlockSyntax, binding: Binding) -> Bool {
        guard binding.preservesIdentity, let item = block.statements.last,
              !binding.mutable || block.statements.count == 1 else { return false }
        if let statement = item.item.as(ThrowStmtSyntax.self) {
            return original(statement.expression, binding: binding)
        }
        if let condition = item.item.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self),
           let alternative = condition.elseBody?.as(CodeBlockSyntax.self) {
            return propagates(condition.body, binding: binding) && propagates(alternative, binding: binding)
        }
        guard let statement = item.item.as(ReturnStmtSyntax.self),
              let call = statement.expression?.as(FunctionCallExprSyntax.self),
              let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              symbol(member.declName.baseName)?.components == ["Swift", "Result", "failure(_:)"],
              let value = call.arguments.onlyElement?.expression else { return false }
        return original(value, binding: binding)
    }

    func narrows(_ block: CodeBlockSyntax, binding: Binding, accepted: Set<String>) -> Bool {
        guard !binding.mutable, let first = block.statements.first?.item.as(GuardStmtSyntax.self),
              propagates(first.body, binding: binding) else { return false }
        return first.conditions.contains { condition in
            let source: ExprSyntax
            let type: TypeSyntax
            if let optional = condition.condition.as(OptionalBindingConditionSyntax.self),
               let cast = optional.initializer?.value.as(AsExprSyntax.self),
               cast.questionOrExclamationMark?.text == "?" {
                source = cast.expression
                type = cast.type
            } else if let test = condition.condition.as(ExprSyntax.self)?.as(IsExprSyntax.self) {
                source = test.expression
                type = test.type
            } else {
                return false
            }
            guard original(source, binding: binding), let token = type.lastToken(viewMode: .sourceAccurate),
                  let name = symbol(token)?.components.joined(separator: ".") else { return false }
            return accepted.contains(name)
        }
    }

    func hasOpenDomain(_ clause: CatchClauseSyntax, binding: Binding, contents: String) -> Bool {
        let start = clause.catchKeyword.endPositionBeforeTrailingTrivia.utf8Offset
        let end = clause.body.rightBrace.endPositionBeforeTrailingTrivia.utf8Offset
        let prefix = " \(binding.mutable ? "var" : "let") \(binding.name) { _ = "
        let offset = start + prefix.utf8.count
        var bytes = Array(contents.utf8)
        bytes.replaceSubrange(start..<end, with: (prefix + binding.name + "; Swift.fatalError() }").utf8)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: ByteCount(offset), arguments: inputs
            )
            guard let info = try? request.sendIfNotDisabled(),
                  let declaration = info["key.fully_annotated_decl"] as? String,
                  let type = info["key.typename"] as? String, ["any Error", "any Swift.Error", "Error"].contains(type)
            else { return false }
            return declaration.contains("usr=\"s:s5ErrorP\"")
        }
    }
}
