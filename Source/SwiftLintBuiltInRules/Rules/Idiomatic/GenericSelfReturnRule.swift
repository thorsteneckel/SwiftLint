import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct GenericSelfReturnRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "generic_self_return",
        name: "Generic Self Return",
        description: "Use Self when a private final class is the only possible generic result at every call",
        rationale: """
            A type parameter constrained to its enclosing final class cannot select a distinct concrete
            subclass. For an identity method or zero-argument factory, the analyzer verifies each direct
            call's target and result before and after removing the generic parameter. A metatype argument
            must select that same class. Public API, additional constraints, protocol requirements, method
            values and callers requesting an independent generic result are exempt.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            class Base {}
            final class Derived: Base {}
            func make<T: Base>(_ value: T) -> T { value }
            """,
        ]),
        triggeringExamples: #examples([
            """
            private final class Token {
                func identity<↓T: Token>() -> T { self as! T }
            }
            private func use(_ token: Token) -> Token { token.identity() }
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
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments),
              let witnesses = path.methodWitnessUSRs(compilerArguments: compilerArguments) else { return [] }
        let context = Context(file: file, path: path, arguments: compilerArguments,
                              types: SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments))
        return visitor.candidates.compactMap { candidate in
            let name = Identifier(candidate.function.name)?.name ?? candidate.function.name.text
            guard !visitor.conditional.contains(name), !visitor.conditional.contains(candidate.owner.text),
                  candidate.preservesCallers(visitor.uses[name] ?? [], witnesses: witnesses, context: context)
            else { return nil }
            let location = Location(file: file, position: candidate.parameter.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()
        var uses = [String: [DeclReferenceExprSyntax]]()
        var conditional = Set<String>()

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            if let name = Identifier(node.baseName)?.name {
                uses[name, default: []].append(node)
            }
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditional.formUnion(node.tokens(viewMode: .sourceAccurate).compactMap { Identifier($0)?.name })
        }
    }
}

private extension GenericSelfReturnRule {
    struct Context {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]
        let types: SourceKitExpressionTypes

        func usr(_ token: TokenSyntax) -> String? {
            path.genericSymbol(at: token.genericOffset, arguments: arguments)?.symbolIdentifier
        }
    }

    struct Candidate {
        let function: FunctionDeclSyntax
        let parameter: GenericParameterSyntax
        let owner: TokenSyntax
        let bound: TokenSyntax
        let metatype: TokenSyntax?
        let constructor: TokenSyntax?
        let edits: [Edit]

        init?(_ function: FunctionDeclSyntax) {
            let validModifiers = ["private", "fileprivate", "internal", "final"]
            guard function.attributes.isEmpty, function.genericWhereClause == nil,
                  function.signature.effectSpecifiers == nil,
                  function.name.text != "callAsFunction", Identifier(function.name) != nil,
                  function.modifiers.allSatisfy({ validModifiers.contains($0.name.text) }),
                  let block = function.parent?.parent?.parent?.as(MemberBlockSyntax.self),
                  let enclosing = block.parent?.as(ClassDeclSyntax.self), enclosing.attributes.isEmpty,
                  enclosing.inheritanceClause == nil, enclosing.genericParameterClause == nil,
                  enclosing.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
                  enclosing.modifiers.contains(where: { ["private", "fileprivate"].contains($0.name.text) }),
                  enclosing.modifiers.contains(where: { $0.name.text == "final" }),
                  let generics = function.genericParameterClause, let parameter = generics.parameters.onlyElement,
                  let bound = parameter.inheritedType?.as(IdentifierTypeSyntax.self)?.name,
                  generics.tokens(viewMode: .sourceAccurate).map(\.text) ==
                      ["<", parameter.name.text, ":", bound.text, ">"],
                  bound.text == enclosing.name.text, let result = function.signature.returnClause?.type,
                  result.trimmedDescription == parameter.name.text,
                  let statement = function.body?.statements.onlyElement,
                  let expression = statement.item.as(ReturnStmtSyntax.self)?.expression ??
                      statement.item.as(ExprSyntax.self)
            else { return nil }
            var edits = [Edit(generics, ""), Edit(result, "Self")]
            let parameters = function.signature.parameterClause.parameters
            var argument: TokenSyntax?
            if parameters.isNotEmpty {
                guard let input = parameters.onlyElement, input.attributes.isEmpty, input.modifiers.isEmpty,
                      input.defaultValue == nil, input.ellipsis == nil,
                      let type = input.type.as(MetatypeTypeSyntax.self), type.metatypeSpecifier.text == "Type",
                      type.baseType.trimmedDescription == parameter.name.text else { return nil }
                edits.append(Edit(type.baseType, enclosing.name.text))
                argument = input.secondName ?? input.firstName
            }
            if let cast = expression.as(AsExprSyntax.self),
               cast.questionOrExclamationMark?.tokenKind == .exclamationMark,
               cast.expression.as(DeclReferenceExprSyntax.self)?.baseName.text == "self",
               cast.type.trimmedDescription == parameter.name.text {
                edits.append(Edit(cast, "self"))
                constructor = nil
            } else {
                guard let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                      call.trailingClosure == nil,
                      let method = call.calledExpression.as(MemberAccessExprSyntax.self),
                      method.declName.baseName.text == "init", let base = method.base?.as(DeclReferenceExprSyntax.self),
                      base.baseName.text == parameter.name.text || base.baseName.text == argument?.text
                else { return nil }
                edits.append(Edit(base, "Self"))
                constructor = method.declName.baseName
            }
            self.function = function
            self.parameter = parameter
            owner = enclosing.name
            self.bound = bound
            metatype = argument
            self.edits = edits.sorted { $0.range.lowerBound < $1.range.lowerBound }
        }

        func preservesCallers(
            _ references: [DeclReferenceExprSyntax], witnesses: Set<String>, context: Context
        ) -> Bool {
            let declarationOffset = function.name.genericOffset
            guard let declaration = context.path.genericSymbol(at: declarationOffset, arguments: context.arguments),
                  declaration.kind == "source.lang.swift.decl.function.method.instance",
                  declaration.value["key.overrides"] == nil,
                  let method = declaration.symbolIdentifier, !witnesses.contains(method),
                  let module = declaration.moduleName,
                  let type = context.usr(owner), context.usr(bound) == type else { return false }
            let expected = module + "." + owner.text
            var calls = [FunctionCallExprSyntax]()
            var others = [(Int, String)]()
            for reference in references {
                guard let symbol = context.usr(reference.baseName) else { return false }
                if symbol == method {
                    guard let call = directCall(reference, ownerUSR: type, context: context),
                          context.types[call] == expected else { return false }
                    calls.append(call)
                } else {
                    others.append((reference.baseName.genericOffset, symbol))
                }
            }
            guard calls.isNotEmpty else { return false }
            return verifies(calls, others: others, method: method, expected: expected, context: context)
        }

        private func verifies(
            _ calls: [FunctionCallExprSyntax],
            others: [(Int, String)],
            method: String,
            expected: String,
            context: Context
        ) -> Bool {
            let ctor = constructor.flatMap(context.usr)
            guard constructor == nil || ctor != nil else { return false }
            var bytes = Array(context.file.contents.utf8)
            for edit in edits.reversed() {
                bytes.replaceSubrange(edit.range, with: edit.text.utf8)
            }
            guard let revised = String(bytes: bytes, encoding: .utf8) else { return false }
            let args = context.arguments
            return context.path.withTypeCheckedBuffer(contents: revised, compilerArguments: args) { path, inputs in
                func checked(_ offset: Int) -> String? {
                    path.genericSymbol(at: moved(offset), arguments: inputs)?.symbolIdentifier
                }
                guard let newMethod = checked(function.name.genericOffset), newMethod != method,
                      others.allSatisfy({ checked($0.0) == $0.1 }),
                      constructor.map({ checked($0.genericOffset) == ctor }) != false else { return false }
                let types = SourceKitExpressionTypes(file: path, compilerArguments: inputs)
                return calls.allSatisfy { call in
                    guard let token = call.genericName, checked(token.genericOffset) == newMethod else { return false }
                    let range = call.genericRange
                    return types[moved(range.lowerBound)..<moved(range.upperBound)] == expected
                }
            }
        }

        private func directCall(
            _ reference: DeclReferenceExprSyntax, ownerUSR: String, context: Context
        ) -> FunctionCallExprSyntax? {
            let callee: ExprSyntax
            if let member = reference.parent?.as(MemberAccessExprSyntax.self), member.declName.id == reference.id {
                guard let receiver = member.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                      receiver.text == "self" || receiver.refersToImmutableLocalValue(
                          in: context.file, path: context.path, compilerArguments: context.arguments
                      ) else { return nil }
                callee = ExprSyntax(member)
            } else {
                callee = ExprSyntax(reference)
            }
            guard let call = callee.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == callee.id,
                  call.trailingClosure == nil, call.additionalTrailingClosures.isEmpty else { return nil }
            if metatype == nil {
                return call.arguments.isEmpty ? call : nil
            }
            guard let argument = call.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self),
                  argument.declName.baseName.text == "self",
                  let name = argument.base?.as(DeclReferenceExprSyntax.self)?.baseName,
                  context.usr(name) == ownerUSR else { return nil }
            return call
        }

        private func moved(_ offset: Int) -> Int {
            edits.filter { $0.range.upperBound <= offset }.reduce(offset) { $0 + $1.text.utf8.count - $1.range.count }
        }
    }

    struct Edit {
        let range: Range<Int>
        let text: String

        init(_ node: some SyntaxProtocol, _ text: String) {
            range = node.genericRange
            self.text = text
        }
    }
}

private extension SyntaxProtocol {
    var genericOffset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }
    var genericRange: Range<Int> { genericOffset..<endPositionBeforeTrailingTrivia.utf8Offset }
}

private extension FunctionCallExprSyntax {
    var genericName: TokenSyntax? {
        calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
            calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
    }
}

private extension URL {
    func genericSymbol(at offset: Int, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}
