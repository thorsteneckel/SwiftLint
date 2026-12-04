import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct BooleanConditionalOrRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "boolean_conditional_or",
        name: "Boolean Conditional Or",
        description: "Use logical OR when a ternary returns its own true condition",
        rationale: """
            If an immutable local Boolean is true, reading it again in the true branch yields true.
            Swift's built-in OR evaluates the alternative only when the condition is false.
            The analyzer checks that both reads refer to the same stored value and that the replacement
            uses the standard short-circuiting operator.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ b: Bool, _ c: Bool) -> Bool { b ? c : b }",
            "struct Box { var b: Bool { .random() }; func f() -> Bool { b ? b : false } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ b: Bool, _ c: Bool) -> Bool { b ↓? b : c }",
            "func f(_ b: Bool) -> Bool { b ↓? b : false }",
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
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            let node = candidate.node
            guard [types[node], types[node.condition], types[node.thenExpression], types[node.elseExpression]]
                .allSatisfy({ $0 == "Swift.Bool" }),
                candidate.condition.refersToImmutableLocalValue(
                    in: file, path: path, compilerArguments: compilerArguments
                ),
                let symbol = candidate.identity(candidate.condition, in: path, args: compilerArguments),
                candidate.identity(candidate.repeated, in: path, args: compilerArguments) == symbol,
                candidate.fallback.isSupported(types: types, file: file, path: path, args: compilerArguments),
                candidate.verifies(symbol: symbol, contents: bytes, path: path, args: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: node.questionMark.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension BooleanConditionalOrRule {
    enum Fallback {
        case literal
        case value(TokenSyntax)
        case call(FunctionCallExprSyntax, TokenSyntax)

        init?(_ expression: ExprSyntax) {
            if expression.is(BooleanLiteralExprSyntax.self) {
                self = .literal
            } else if let name = expression.as(DeclReferenceExprSyntax.self)?.baseName {
                self = .value(name)
            } else if let call = expression.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                      call.trailingClosure == nil, let name = call.calledExpression.as(DeclReferenceExprSyntax.self) {
                self = .call(call, name.baseName)
            } else {
                return nil
            }
        }

        var name: TokenSyntax? {
            switch self {
            case .literal: nil
            case let .value(token), let .call(_, token): token
            }
        }

        func isSupported(types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, args: [String]) -> Bool {
            switch self {
            case .literal: true
            case let .value(name): name.refersToImmutableLocalValue(in: file, path: path, compilerArguments: args)
            case let .call(call, _): types[call.calledExpression] == "() -> Swift.Bool"
            }
        }
    }

    struct Candidate {
        let node: TernaryExprSyntax
        let condition: TokenSyntax
        let repeated: TokenSyntax
        let fallback: Fallback

        init?(_ node: TernaryExprSyntax) {
            guard let condition = node.condition.as(DeclReferenceExprSyntax.self)?.baseName,
                  let repeated = node.thenExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let fallback = Fallback(node.elseExpression),
                  !node.hasError, node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.node = node
            self.condition = condition
            self.repeated = repeated
            self.fallback = fallback
        }

        func identity(_ token: TokenSyntax, in path: URL, args: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).flatMap { SourceKittenDictionary($0).usr }
        }

        func verifies(symbol: String, contents: [UInt8], path: URL, args: [String]) -> Bool {
            let fallbackSymbol = fallback.name.flatMap { identity($0, in: path, args: args) }
            guard fallback.name == nil || fallbackSymbol != nil else { return false }
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let extent = start..<node.endPositionBeforeTrailingTrivia.utf8Offset
            let prefix = "(" + condition.text + " "
            let expression = prefix + "|| " + node.elseExpression.trimmedDescription + ")"
            guard extent.upperBound <= contents.count else { return false }
            var bytes = contents
            bytes.replaceSubrange(extent, with: expression.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let position = AbsolutePosition(utf8Offset: start + prefix.utf8.count)
            guard let token = Parser.parse(source: source).token(at: position),
                  let sequence = token.parent?.parent?.parent?.as(SequenceExprSyntax.self),
                  let first = sequence.elements.first?.as(DeclReferenceExprSyntax.self)?.baseName,
                  let last = sequence.elements.last, let newFallback = Fallback(last) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[sequence] == "Swift.Bool" && types[last] == "Swift.Bool" &&
                    token.refersToStandardLibrarySymbol(named: "||(_:_:)", in: file, compilerArguments: args) &&
                    identity(first, in: file, args: args) == symbol &&
                    newFallback.name.flatMap { identity($0, in: file, args: args) } == fallbackSymbol
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: TernaryExprSyntax) {
            if let candidate = Candidate(node) { candidates.append(candidate) }
        }
    }
}
