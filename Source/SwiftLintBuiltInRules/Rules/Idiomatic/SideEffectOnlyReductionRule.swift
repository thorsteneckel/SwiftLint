import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct SideEffectOnlyReductionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "side_effect_only_reduction",
        name: "Side Effect Only Reduction",
        description: "Use a for loop when a discarded reduction only runs an action for each element",
        rationale: """
            A reduction accumulates a result. When the result is explicitly discarded, the seed is the
            standard integer zero and the closure only passes each element to an action, a for loop expresses
            the same traversal directly. The analyzer verifies the proposed loop with the compiler, including
            its element type and selected action. Throwing actions keep their try and traversal order.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func total(_ a: [Int]) -> Int { a.reduce(into: 0) { $0 += $1 } }",
            "func f(_ a: [Int], _ sink: (Int) -> Void) { for x in a { sink(x) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int], _ sink: (Int) -> Void) { _ = a.↓reduce(into: 0) { _, x in sink(x) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let syntax = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(syntax)
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.calls.compactMap { call in
            guard call.verifies(in: file, path: path, arguments: compilerArguments, types: types) else { return nil }
            let location = Location(file: file, position: call.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [Reduction]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let call = Reduction(node) {
                calls.append(call)
            }
        }
    }
}

private extension SideEffectOnlyReductionRule {
    struct Reduction {
        let node: FunctionCallExprSyntax
        let discarded: Syntax
        let base: DeclReferenceExprSyntax
        let name: TokenSyntax
        let seed: ExprSyntax
        let element: TokenSyntax
        let action: ExprSyntax
        let invocation: FunctionCallExprSyntax
        let callee: TokenSyntax
        let input: DeclReferenceExprSyntax

        init?(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "reduce", let base = member.base?.as(DeclReferenceExprSyntax.self),
                  let seed = node.arguments.onlyElement, seed.label?.text == "into",
                  seed.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "0",
                  let closure = node.trailingClosure, node.additionalTrailingClosures.isEmpty,
                  let signature = closure.signature, signature.capture == nil, signature.attributes.isEmpty,
                  case let .simpleInput(parameters) = signature.parameterClause, parameters.count == 2,
                  let element = parameters.last?.name, Identifier(element) != nil,
                  let action = closure.statements.onlyElement?.item.as(ExprSyntax.self),
                  let call = Self.unwrapped(action)?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let callee = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let input = call.arguments.onlyElement?.expression.as(DeclReferenceExprSyntax.self),
                  let discarded = Self.discard(of: node), discarded.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.node = node
            self.discarded = discarded
            self.base = base
            name = member.declName.baseName
            self.seed = seed.expression
            self.element = element
            self.action = action
            invocation = call
            self.callee = callee
            self.input = input
        }

        func verifies(in file: SwiftLintFile, path: URL, arguments: [String], types: SourceKitExpressionTypes) -> Bool {
            let args = arguments
            guard name.refersToStandardLibrarySymbol(named: "reduce(into:_:)", in: path, compilerArguments: args),
                  base.baseName.refersToImmutableLocalValue(in: file, path: path, compilerArguments: args),
                  let elementType = types[input], Self.scalars.contains(elementType),
                  types[base] == "Swift.Array<\(elementType)>", types[seed] == "Swift.Int", types[node] == "Swift.Int",
                  let bound = element.reductionUSR(in: path, arguments: args),
                  input.baseName.reductionUSR(in: path, arguments: args) == bound,
                  let actionUSR = verifiedAction(in: path, arguments: args, types: types),
                  let baseUSR = base.baseName.reductionUSR(in: path, arguments: args) else { return false }
            let start = discarded.positionAfterSkippingLeadingTrivia.utf8Offset
            let header = "for \(element.text) in "
            let prefix = header + base.trimmedDescription + " { "
            let body = prefix + action.trimmedDescription + " }"
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<discarded.endPositionBeforeTrailingTrivia.utf8Offset, with: body.utf8)
            guard let revised = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: revised, compilerArguments: args) { alternate, inputs in
                let baseOffset = start + header.utf8.count
                let shift = start + prefix.utf8.count - action.positionAfterSkippingLeadingTrivia.utf8Offset
                let variable = input.baseName.positionAfterSkippingLeadingTrivia.utf8Offset + shift
                let actionOffset = callee.positionAfterSkippingLeadingTrivia.utf8Offset + shift
                let types = SourceKitExpressionTypes(file: alternate, compilerArguments: inputs)
                guard let loopValue = alternate.reductionUSR(at: start + 4, arguments: inputs) else { return false }
                return alternate.reductionUSR(at: actionOffset, arguments: inputs) == actionUSR &&
                    alternate.reductionUSR(at: variable, arguments: inputs) == loopValue &&
                    alternate.reductionUSR(at: baseOffset, arguments: inputs) == baseUSR &&
                    types[variable..<(variable + input.trimmedDescription.utf8.count)] == elementType
            }
        }

        private func verifiedAction(in path: URL, arguments: [String], types: SourceKitExpressionTypes) -> String? {
            guard let callableType = types[invocation.calledExpression], callableType.hasSuffix(" -> ()"),
                  types[invocation] == "()", let symbol = path.reductionSymbol(
                      at: callee.positionAfterSkippingLeadingTrivia.utf8Offset, arguments: arguments
                  ) else { return nil }
            if symbol.kind == "source.lang.swift.ref.function.free" {
                guard symbol.name?.count(where: { $0 == ":" }) == 1 else { return nil }
            } else if symbol.kind != "source.lang.swift.ref.var.local" {
                return nil
            }
            return symbol.symbolIdentifier
        }

        private static let scalars = Set(["Int", "UInt", "UInt8", "Bool", "String", "Double", "Float"].map {
            "Swift." + $0
        })

        private static func unwrapped(_ expression: ExprSyntax) -> ExprSyntax? {
            guard let tried = expression.as(TryExprSyntax.self) else { return expression }
            return tried.questionOrExclamationMark == nil ? tried.expression : nil
        }

        private static func discard(of call: FunctionCallExprSyntax) -> Syntax? {
            let expression: ExprSyntax
            if let tried = call.parent?.as(TryExprSyntax.self) {
                guard tried.questionOrExclamationMark == nil else { return nil }
                expression = ExprSyntax(tried)
            } else {
                expression = ExprSyntax(call)
            }
            if let assignment = expression.parent?.as(InfixOperatorExprSyntax.self),
               assignment.rightOperand.id == expression.id,
               assignment.operator.is(AssignmentExprSyntax.self),
               assignment.leftOperand.is(DiscardAssignmentExprSyntax.self),
               assignment.parent?.is(CodeBlockItemSyntax.self) == true {
                return Syntax(assignment)
            }
            guard let initializer = expression.parent?.as(InitializerClauseSyntax.self),
                  let binding = initializer.parent?.as(PatternBindingSyntax.self),
                  binding.pattern.is(WildcardPatternSyntax.self), binding.typeAnnotation == nil,
                  let decl = binding.parent?.parent?.as(VariableDeclSyntax.self), decl.bindings.count == 1,
                  decl.attributes.isEmpty, decl.modifiers.isEmpty else { return nil }
            return decl.parent?.is(CodeBlockItemSyntax.self) == true ? Syntax(decl) : nil
        }
    }
}

private extension URL {
    func reductionUSR(at offset: Int, arguments: [String]) -> String? {
        reductionSymbol(at: offset, arguments: arguments)?.symbolIdentifier
    }

    func reductionSymbol(at offset: Int, arguments: [String]) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}

private extension TokenSyntax {
    func reductionUSR(in path: URL, arguments: [String]) -> String? {
        path.reductionUSR(at: positionAfterSkippingLeadingTrivia.utf8Offset, arguments: arguments)
    }
}
