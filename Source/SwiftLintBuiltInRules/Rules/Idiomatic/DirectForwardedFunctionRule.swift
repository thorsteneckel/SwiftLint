import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct DirectForwardedFunctionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "direct_forwarded_function",
        name: "Direct Forwarded Function",
        description: "Pass a free function directly when a closure only forwards its arguments in order",
        rationale: """
            A synchronous closure that forwards its inputs unchanged can use a reference to the same free
            function. The analyzer compares compiler-resolved identities and types in the original and revised
            code for typed bindings and standard array operations. A map over tuples may also forward ordered
            tuple positions to the same free function. Bound methods, autoclosures and isolated
            or effectful signatures can change when values are captured or evaluated.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func twice(_ x: Int) -> Int { x * 2 }; let f: (Int) -> Int = { twice($0 + 1) }",
            "struct Box { func read(_ x: Int) -> Int { x } }; let box = Box(); let f: (Int) -> Int = { box.read($0) }",
        ]),
        triggeringExamples: #examples([
            "func twice(_ x: Int) -> Int { x * 2 }; let f: (Int) -> Int = ↓{ twice($0) }",
            "func twice(_ x: Int) -> Int { x * 2 }; func f(_ a: [Int]) -> [Int] { a.map ↓{ n in twice(n) } }",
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
        guard visitor.candidates.isNotEmpty, visitor.freeFunctions.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            let name = candidate.function.baseName
            guard let symbol = candidate.symbol(of: name, in: path, arguments: compilerArguments),
                  symbol.kind == "source.lang.swift.ref.function.free", let usr = symbol.usr,
                  symbol.value["key.filepath"] as? String == path.filepath,
                  let offset = symbol.value["key.offset"] as? Int64,
                  visitor.freeFunctions[Int(offset)] == candidate.arity,
                  let functionType = candidate.forwardedFunctionType(types),
                  candidate.verifies(functionType: functionType, usr: usr, contents: bytes,
                                     context: Context(path: path, arguments: compilerArguments, types: types))
            else { return nil }
            let location = Location(file: file, position: candidate.closure.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension DirectForwardedFunctionRule {
    struct Context {
        let path: URL
        let arguments: [String]
        let types: SourceKitExpressionTypes
    }

    struct ArrayOperation {
        let call: FunctionCallExprSyntax
        let member: MemberAccessExprSyntax
        let receiver: DeclReferenceExprSyntax
    }

    struct Candidate {
        let closure: ClosureExprSyntax
        let function: DeclReferenceExprSyntax
        let arity: Int
        let operation: ArrayOperation?
        let tupleForwarding: (reference: DeclReferenceExprSyntax, call: FunctionCallExprSyntax)?

        init?(_ closure: ClosureExprSyntax) {
            guard let item = closure.statements.onlyElement,
                  let call = item.item.as(FunctionCallExprSyntax.self) ??
                    item.item.as(ReturnStmtSyntax.self)?.expression?.as(FunctionCallExprSyntax.self),
                  let function = call.calledExpression.as(DeclReferenceExprSyntax.self),
                  call.arguments.isNotEmpty, call.trailingClosure == nil,
                  !closure.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }), Self.ordinaryScope(closure) else { return nil }
            let explicit: [String]?
            if let signature = closure.signature {
                guard signature.attributes.isEmpty, signature.effectSpecifiers == nil, signature.returnClause == nil,
                      signature.capture == nil,
                      let parameters = signature.parameterClause?.as(ClosureShorthandParameterListSyntax.self)
                else { return nil }
                explicit = parameters.map(\.name.text)
            } else {
                explicit = nil
            }
            let forwarded = call.arguments.compactMap { $0.expression.as(DeclReferenceExprSyntax.self)?.baseName.text }
            if forwarded.count == call.arguments.count {
                let names = explicit ?? (0..<forwarded.count).map { "$\($0)" }
                guard names.count == forwarded.count,
                      zip(names, forwarded).allSatisfy({ $0.utf8.elementsEqual($1.utf8) }) else { return nil }
                tupleForwarding = nil
            } else {
                guard call.arguments.count >= 2, let tupleName = (explicit ?? ["$0"]).onlyElement,
                      let first = call.arguments.first?.expression.as(MemberAccessExprSyntax.self),
                      let ref = first.base?.as(DeclReferenceExprSyntax.self),
                      call.arguments.enumerated().allSatisfy({ index, arg in
                          guard let member = arg.expression.as(MemberAccessExprSyntax.self),
                                let base = member.base?.as(DeclReferenceExprSyntax.self) else { return false }
                          return member.declName.baseName.text == String(index) &&
                              base.baseName.text.utf8.elementsEqual(tupleName.utf8)
                      }) else { return nil }
                tupleForwarding = (ref, call)
            }
            if let binding = closure.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
               binding.typeAnnotation?.type.is(FunctionTypeSyntax.self) == true {
                operation = nil
            } else if let outer = closure.parent?.as(FunctionCallExprSyntax.self),
                      outer.leftParen == nil, outer.trailingClosure?.id == closure.id,
                      outer.additionalTrailingClosures.isEmpty,
                      let member = outer.calledExpression.as(MemberAccessExprSyntax.self),
                      ["map", "filter", "compactMap", "forEach"].contains(member.declName.baseName.text),
                      let receiver = member.base?.as(DeclReferenceExprSyntax.self) {
                operation = ArrayOperation(call: outer, member: member, receiver: receiver)
            } else {
                return nil
            }
            self.closure = closure
            self.function = function
            arity = call.arguments.count
        }

        func forwardedFunctionType(_ types: SourceKitExpressionTypes) -> String? {
            guard let callable = types[function], let closureType = types[closure] else { return nil }
            guard let tupleForwarding else { return callable == closureType ? callable : nil }
            guard operation?.member.declName.baseName.text == "map", let tupleType = types[tupleForwarding.reference],
                  let result = types[tupleForwarding.call], closureType == "(\(tupleType)) -> \(result)"
            else { return nil }
            let source = Parser.parse(source: "typealias Input = " + tupleType)
            guard !source.hasError, let alias = source.statements.onlyElement?.item.as(TypeAliasDeclSyntax.self),
                  let tuple = alias.initializer.value.as(TupleTypeSyntax.self), tuple.elements.count == arity
            else { return nil }
            let parts = tuple.elements.map(\.type.trimmedDescription)
            return callable == "(" + parts.joined(separator: ", ") + ") -> " + result ? callable : nil
        }

        func verifies(functionType: String, usr: String, contents: [UInt8], context: Context) -> Bool {
            let start = operation?.member.endPositionBeforeTrailingTrivia.utf8Offset ??
                closure.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = closure.endPositionBeforeTrailingTrivia.utf8Offset
            guard start <= end, end <= contents.count else { return false }
            let name = function.baseName.text
            let replacement = operation == nil ? name : "(\(name))"
            var bytes = contents
            bytes.replaceSubrange(start..<end, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let offset = operation == nil ? start : start + 1
            let tree = Parser.parse(source: source)
            guard let token = tree.token(at: AbsolutePosition(utf8Offset: offset)) else { return false }
            return SourceKitEditorPreview.verify(
                source, replacing: context.path, compilerArguments: context.arguments
            ) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard types[offset..<(offset + name.utf8.count)] == functionType,
                      symbol(of: token, in: file, arguments: args)?.usr == usr else { return false }
                guard let operation else { return true }
                let revised = Context(path: file, arguments: args, types: types)
                let end = start + replacement.utf8.count
                return verifyOperation(operation, original: context, revised: revised, end: end)
            }
        }

        func symbol(of token: TokenSyntax, in path: URL, arguments: [String]) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        private func verifyOperation(
            _ operation: ArrayOperation, original: Context, revised: Context, end: Int
        ) -> Bool {
            let method = operation.member.declName.baseName
            guard let arr = original.types[operation.receiver], arr.hasPrefix("Swift.Array<"),
                  revised.types[operation.receiver] == arr, let result = original.types[operation.call],
                  revised.types[operation.call.positionAfterSkippingLeadingTrivia.utf8Offset..<end] == result,
                  method.refersToStandardLibrarySymbol(named: method.text + "(_:)", in: original.path,
                                                       compilerArguments: original.arguments) else { return false }
            return [method, operation.receiver.baseName].allSatisfy { token in
                guard let usr = symbol(of: token, in: original.path, arguments: original.arguments)?.usr
                else { return false }
                return symbol(of: token, in: revised.path, arguments: revised.arguments)?.usr == usr
            }
        }

        private static func ordinaryScope(_ closure: ClosureExprSyntax) -> Bool {
            var ancestor = closure.parent
            while let node = ancestor {
                if node.is(ClosureExprSyntax.self) || node.isProtocol((any DeclGroupSyntax).self) { return false }
                if let decl = node.asProtocol((any WithAttributesSyntax).self), decl.attributes.isNotEmpty {
                    return false
                }
                if let function = node.as(FunctionDeclSyntax.self), function.signature.effectSpecifiers != nil {
                    return false
                }
                ancestor = node.parent
            }
            return true
        }
    }

    final class Visitor: SyntaxVisitor {
        var freeFunctions = [Int: Int]()
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionDeclSyntax) {
            let parameters = node.signature.parameterClause.parameters
            guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, node.attributes.isEmpty,
                  node.genericParameterClause == nil, node.genericWhereClause == nil,
                  node.signature.effectSpecifiers == nil,
                  parameters.allSatisfy({ parameter in
                      parameter.attributes.isEmpty && parameter.modifiers.isEmpty && parameter.defaultValue == nil &&
                          parameter.ellipsis == nil && Self.isPlainInput(parameter.type)
                  }) else { return }
            freeFunctions[node.name.positionAfterSkippingLeadingTrivia.utf8Offset] = parameters.count
        }

        private static func isPlainInput(_ type: TypeSyntax) -> Bool {
            if type.is(IdentifierTypeSyntax.self) { return true }
            guard let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count > 1 else { return false }
            return tuple.elements.allSatisfy { $0.ellipsis == nil && $0.type.is(IdentifierTypeSyntax.self) }
        }

        override func visitPost(_ node: ClosureExprSyntax) {
            if let candidate = Candidate(node) { candidates.append(candidate) }
        }
    }
}
