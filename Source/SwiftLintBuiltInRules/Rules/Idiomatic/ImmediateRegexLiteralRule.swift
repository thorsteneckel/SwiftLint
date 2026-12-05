import Foundation
import SwiftLintCore
import SwiftSyntax

struct ImmediateRegexLiteralRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "immediate_regex_literal",
        name: "Immediate Regex Literal",
        description: "Pass a fixed regex literal directly to a Swift string matching operation",
        rationale: """
            A fixed regex constructed at the point of matching can be checked during compilation.
            The analyzer verifies the literal, the selected Swift matching overload and the result type
            in the original source context. A Boolean containment test or a standard comparison with nil
            only observes whether a match exists. When captures are used, their types must stay identical.

            The rule checks directly passed constructors. A stored regex can be reused between calls.
            Dynamic patterns, optional error recovery and Foundation's ICU matching use different contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func check(_ s: String, pattern: String) throws -> Bool { try s.contains(Regex(pattern)) }",
        ]),
        triggeringExamples: #examples([
            #"func check(_ s: String) throws -> Bool { try s.contains(↓Regex("[0-9]+")) }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let context = Context(file: file, path: path, arguments: compilerArguments, types: types)
        return visitor.calls.compactMap { call in
            guard let literal = context.literal(for: call) else { return nil }
            let location = Location(file: file, position: call.pattern.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Pass `\(literal)` directly to `\(call.method.text)`")
        }
    }

    private struct Context {
        let file: SwiftLintFile
        let path: URL
        let arguments: [String]
        let types: SourceKitExpressionTypes

        func literal(for match: Match) -> String? {
            guard let receiver = types[match.base], ["Swift.String", "Swift.Substring"].contains(receiver),
                  let input = types[match.pattern.call], let output = types[match.outer],
                  let consumer = ResolvedSymbolPath(at: match.method, in: path, compilerArguments: arguments,
                                                    requiringSystem: true),
                  consumer.components.count == 3, consumer.components.prefix(2) == ["Swift", "BidirectionalCollection"],
                  let literal = match.pattern.literal(in: path, arguments: arguments) else { return nil }
            let argument = match.pattern.expression
            let start = argument.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = argument.endPositionBeforeTrailingTrivia.utf8Offset
            let delta = literal.utf8.count - (end - start)
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(start..<end, with: literal.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return nil }
            let comparison = nilComparison(of: match)
            let verified = path.withTypeCheckedBuffer(
                contents: source, compilerArguments: arguments
            ) { virtual, inputs in
                let method = match.method.positionAfterSkippingLeadingTrivia.utf8Offset
                guard StandardRegexConstruction.symbols(at: method, in: virtual, arguments: inputs)
                    .contains(consumer.preciseIdentifier) else { return false }
                let after = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
                guard match.pattern.call.arguments.count == 1 || after[start..<(end + delta)] == input
                else { return false }
                let outerStart = match.outer.positionAfterSkippingLeadingTrivia.utf8Offset
                let outerEnd = match.outer.endPositionBeforeTrailingTrivia.utf8Offset
                if after[outerStart..<(outerEnd + delta)] == output {
                    return true
                }
                guard let comparison else { return false }
                let offset = comparison.offset + (comparison.offset >= end ? delta : 0)
                return StandardRegexConstruction.symbols(at: offset, in: virtual, arguments: inputs)
                    .contains(comparison.usr)
            }
            return verified ? literal : nil
        }

        private func nilComparison(of match: Match) -> (offset: Int, usr: String)? {
            var expression = ExprSyntax(match.outer)
            while let wrapped = expression.parent?.as(TryExprSyntax.self), wrapped.questionOrExclamationMark == nil {
                expression = ExprSyntax(wrapped)
            }
            guard let infix = expression.parent?.as(InfixOperatorExprSyntax.self),
                  infix.leftOperand.is(NilLiteralExprSyntax.self) || infix.rightOperand.is(NilLiteralExprSyntax.self),
                  let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!="].contains(token.text),
                  let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments,
                                                  requiringSystem: true),
                  symbol.components == ["Swift", "Optional", token.text + "(_:_:)"] else { return nil }
            return (token.positionAfterSkippingLeadingTrivia.utf8Offset, symbol.preciseIdentifier)
        }
    }

    private struct Match {
        let outer: FunctionCallExprSyntax
        let base: ExprSyntax
        let method: TokenSyntax
        let pattern: StandardRegexConstruction

        init?(_ outer: FunctionCallExprSyntax) {
            guard let member = outer.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
                  ["contains", "firstMatch", "wholeMatch", "prefixMatch"].contains(member.declName.baseName.text),
                  let argument = outer.arguments.onlyElement?.expression else { return nil }
            let call = argument.as(TryExprSyntax.self)?.expression ?? argument
            guard let constructor = call.as(FunctionCallExprSyntax.self),
                  let pattern = StandardRegexConstruction(constructor) else { return nil }
            var ancestor = Syntax(outer).parent
            while let node = ancestor, !node.is(CodeBlockItemSyntax.self) {
                if node.as(TryExprSyntax.self)?.questionOrExclamationMark?.tokenKind == .postfixQuestionMark {
                    return nil
                }
                ancestor = node.parent
            }
            self.outer = outer
            self.base = base
            method = member.declName.baseName
            self.pattern = pattern
        }
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [Match]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let call = Match(node) {
                calls.append(call)
            }
        }
    }
}
