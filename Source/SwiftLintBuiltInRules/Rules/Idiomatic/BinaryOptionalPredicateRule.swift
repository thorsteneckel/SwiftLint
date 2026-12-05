import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct BinaryOptionalPredicateRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "binary_optional_predicate",
        name: "Binary Optional Predicate",
        description: "Return false for this predicate's nil branch because every caller already treats nil as false",
        rationale: """
            A private predicate that returns only true or nil can express its two observed outcomes with Bool.
            This analyzer checks that all callers use the standard nil-coalescing operator with false. It
            verifies the new function signature, each direct call and its Bool result. A genuine unknown state
            or a caller that observes optionality requires the original contract.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            private func isReady(_ ready: Bool) -> Bool? {
                guard ready else { return nil }
                return true
            }
            private func status(_ ready: Bool) -> Bool? { isReady(ready) }
            """,
        ]),
        triggeringExamples: #examples([
            """
            private func isReady(_ ready: Bool) -> ↓Optional<Swift.Bool> {
                guard ready else { return nil }
                return true
            }
            private func accepts(_ ready: Bool) -> Bool { isReady(ready) ?? false }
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
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard finder.predicates.isNotEmpty, !finder.hasGeneratedUses,
              path.passesSourceKitTypeChecking(compilerArguments: compilerArguments) else { return [] }
        let bytes = Array(file.contents.utf8)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.predicates.compactMap { predicate in
            guard !finder.conditionalNames.contains(predicate.name.text),
                  predicate.isBinary(at: finder.uses[predicate.name.text, default: []], types: types,
                                     bytes: bytes, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: predicate.result.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var predicates = [OptionalPredicate]()
        var uses = [String: [DeclReferenceExprSyntax]]()
        var conditionalNames = Set<String>()
        var hasGeneratedUses = false

        override func visitPost(_ node: FunctionDeclSyntax) {
            if let predicate = OptionalPredicate(node) {
                predicates.append(predicate)
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            uses[node.baseName.text, default: []].append(node)
        }

        override func visitPost(_ node: IfConfigDeclSyntax) {
            conditionalNames.formUnion(node.tokens(viewMode: .sourceAccurate).map(\.text))
        }

        override func visitPost(_: MacroExpansionExprSyntax) { hasGeneratedUses = true }

        override func visitPost(_: MacroExpansionDeclSyntax) { hasGeneratedUses = true }

        override func visitPost(_ node: AttributeSyntax) {
            if node.parent?.parent?.is(ImportDeclSyntax.self) != true {
                hasGeneratedUses = true
            }
        }
    }
}

private struct OptionalPredicate {
    let name: TokenSyntax
    let result: TypeSyntax
    let wrapped: TypeSyntax
    let optional: TokenSyntax?
    let nilValue: TokenSyntax

    init?(_ function: FunctionDeclSyntax) {
        guard function.parent?.parent?.parent?.is(SourceFileSyntax.self) == true, function.attributes.isEmpty,
              ["private", "fileprivate"].contains(function.modifiers.onlyElement?.name.text),
              function.genericParameterClause == nil, function.signature.effectSpecifiers == nil,
              let type = function.signature.returnClause?.type, let body = function.body,
              let branches = body.predicateReturns else { return nil }
        if let optional = type.as(OptionalTypeSyntax.self) {
            wrapped = optional.wrappedType
            self.optional = nil
        } else {
            let arguments: GenericArgumentClauseSyntax?
            if let unqualified = type.as(IdentifierTypeSyntax.self) {
                optional = unqualified.name
                arguments = unqualified.genericArgumentClause
            } else if let qualified = type.as(MemberTypeSyntax.self), qualified.baseType.trimmedDescription == "Swift" {
                optional = qualified.name
                arguments = qualified.genericArgumentClause
            } else {
                return nil
            }
            guard optional?.text == "Optional",
                  let value = arguments?.arguments.onlyElement?.argument.as(TypeSyntax.self)
            else { return nil }
            wrapped = value
        }
        let values = [branches.0, branches.1]
        guard ["Bool", "Swift.Bool"].contains(wrapped.trimmedDescription),
              let nilValue = values.compactMap({ $0.as(NilLiteralExprSyntax.self)?.nilKeyword }).onlyElement,
              values.contains(where: { $0.as(BooleanLiteralExprSyntax.self)?.literal.text == "true" })
        else { return nil }
        name = function.name
        result = type
        self.nilValue = nilValue
    }

    func isBinary(
        at uses: [DeclReferenceExprSyntax],
        types: SourceKitExpressionTypes,
        bytes: [UInt8],
        path: URL,
        arguments: [String]
    ) -> Bool {
        guard let bool = wrapped.lastToken(viewMode: .sourceAccurate),
              bool.refersToStandardLibrarySymbol(named: "Bool", in: path, compilerArguments: arguments),
              optional?.refersToStandardLibrarySymbol(named: "Optional", in: path,
                                                      compilerArguments: arguments) != false,
              let function = path.predicateUSR(at: name.predicateOffset, arguments: arguments) else { return false }
        var calls = [BinaryPredicateCall]()
        var others = [(Int, String)]()
        for use in uses {
            let offset = use.baseName.predicateOffset
            guard let selected = path.predicateUSR(at: offset, arguments: arguments) else { return false }
            if selected != function {
                others.append((offset, selected))
            } else {
                guard let call = BinaryPredicateCall(use), types[call.call] == "Swift.Optional<Swift.Bool>",
                      types[call.expression] == "Swift.Bool",
                      call.coalescing.refersToStandardLibrarySymbol(named: "??(_:_:)", in: path,
                                                                    compilerArguments: arguments)
                else { return false }
                calls.append(call)
            }
        }
        guard calls.isNotEmpty else { return false }
        var revised = bytes
        for call in calls {
            let range = call.coalescing.predicateOffset..<call.expression.endPositionBeforeTrailingTrivia.utf8Offset
            revised.replaceSubrange(range, with: repeatElement(UInt8(32), count: range.count))
        }
        let start = result.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = result.endPositionBeforeTrailingTrivia.utf8Offset
        let text = Array(wrapped.trimmedDescription.utf8)
        revised.replaceSubrange(start..<end, with: text + repeatElement(UInt8(32), count: end - start - text.count))
        let nilStart = nilValue.predicateOffset
        revised.replaceSubrange(nilStart..<(nilStart + 3), with: "false".utf8)
        guard let source = String(bytes: revised, encoding: .utf8) else { return false }
        func moved(_ offset: Int) -> Int { offset > nilStart ? offset + 2 : offset }
        return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            func updated(_ offset: Int) -> String? { virtual.predicateUSR(at: moved(offset), arguments: inputs) }
            guard let revisedFunction = updated(name.predicateOffset), others.allSatisfy({ updated($0.0) == $0.1 })
            else { return false }
            let inferred = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
            return calls.allSatisfy { call in
                let start = moved(call.call.positionAfterSkippingLeadingTrivia.utf8Offset)
                let end = moved(call.call.endPositionBeforeTrailingTrivia.utf8Offset)
                let range = start..<end
                return updated(call.name.predicateOffset) == revisedFunction && inferred[range] == "Swift.Bool"
            }
        }
    }
}

private struct BinaryPredicateCall {
    let name: TokenSyntax
    let call: FunctionCallExprSyntax
    let expression: InfixOperatorExprSyntax
    let coalescing: TokenSyntax

    init?(_ reference: DeclReferenceExprSyntax) {
        guard let call = reference.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == reference.id,
              let expression = call.parent?.as(InfixOperatorExprSyntax.self), expression.leftOperand.id == call.id,
              let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "??",
              expression.rightOperand.as(BooleanLiteralExprSyntax.self)?.literal.text == "false" else { return nil }
        name = reference.baseName
        self.call = call
        self.expression = expression
        coalescing = token
    }
}

private extension CodeBlockSyntax {
    var predicateReturns: (ExprSyntax, ExprSyntax)? {
        guard let first = statements.first?.item else { return nil }
        let left: CodeBlockSyntax
        let right: ExprSyntax?
        if let guarded = first.as(GuardStmtSyntax.self), statements.count == 2 {
            left = guarded.body
            right = statements.last?.item.as(ReturnStmtSyntax.self)?.expression
        } else {
            guard let branch = first.as(ExpressionStmtSyntax.self)?.expression.as(IfExprSyntax.self) else { return nil }
            left = branch.body
            if let other = branch.elseBody?.as(CodeBlockSyntax.self), statements.count == 1 {
                right = other.statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression
            } else if branch.elseBody == nil, statements.count == 2 {
                right = statements.last?.item.as(ReturnStmtSyntax.self)?.expression
            } else {
                return nil
            }
        }
        guard let expression = left.statements.onlyElement?.item.as(ReturnStmtSyntax.self)?.expression, let right
        else { return nil }
        return (expression, right)
    }
}

private extension TokenSyntax {
    var predicateOffset: Int { positionAfterSkippingLeadingTrivia.utf8Offset }
}

private extension URL {
    func predicateUSR(at offset: Int, arguments: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: filepath, offset: ByteCount(offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled())?["key.usr"] as? String
    }
}
