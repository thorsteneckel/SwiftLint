import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ConditionalIntegerMinMaxRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "conditional_integer_min_max",
        name: "Conditional Integer Min or Max",
        description: "Use min or max when a condition returns the smaller or larger of two stable integers",
        rationale: """
            A standard integer comparison that chooses one of its two operands can express its intent
            with `Swift.min` or `Swift.max`. The analyzer checks both branches, the comparison overload,
            and the proposed call in context. Floating-point signed zero and NaN, custom comparisons,
            property reads and other evaluations may depend on the precise branch selected.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: Double, _ b: Double) -> Double { a < b ? a : b }",
            "func f(_ a: Int, _ b: Int) -> Int { a < b ? a : 10 }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: Int, _ b: Int) -> Int { ↓a < b ? a : b }",
            "func f(_ a: Int, _ b: Int) -> Int { ↓if a >= b { return a } else { return b } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let type = types[candidate.left], Self.integerTypes.contains(type),
                  [candidate.right, candidate.thenValue, candidate.elseValue].allSatisfy({ types[$0] == type }),
                  candidate.comparison.refersToStandardLibrarySymbol(
                      named: "\(candidate.comparison.text)(_:_:)", in: path, compilerArguments: compilerArguments
                  ), candidate.stableOperands(in: file, path: path, arguments: compilerArguments),
                  candidate.verifies(type: type, contents: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.original.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Use `Swift.\(candidate.extremum)` for these integers")
        }
    }

    private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}

private extension ConditionalIntegerMinMaxRule {
    struct Candidate {
        let original: ExprSyntax
        let left: ExprSyntax
        let right: ExprSyntax
        let thenValue: ExprSyntax
        let elseValue: ExprSyntax
        let comparison: TokenSyntax
        let extremum: String
        let returns: Bool

        init?(
            _ original: ExprSyntax,
            condition: ExprSyntax,
            thenValue: ExprSyntax,
            elseValue: ExprSyntax,
            returns: Bool
        ) {
            guard let infix = condition.as(InfixOperatorExprSyntax.self),
                  let comparison = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["<", "<=", ">", ">="].contains(comparison.text),
                  original.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            let lhs = infix.leftOperand.trimmedDescription.utf8
            let rhs = infix.rightOperand.trimmedDescription.utf8
            guard !lhs.elementsEqual(rhs) else { return nil }
            let choosesLeft = thenValue.trimmedDescription.utf8.elementsEqual(lhs)
            guard thenValue.trimmedDescription.utf8.elementsEqual(choosesLeft ? lhs : rhs),
                  elseValue.trimmedDescription.utf8.elementsEqual(choosesLeft ? rhs : lhs) else { return nil }
            self.original = original
            left = infix.leftOperand
            right = infix.rightOperand
            self.thenValue = thenValue
            self.elseValue = elseValue
            self.comparison = comparison
            extremum = choosesLeft == comparison.text.hasPrefix("<") ? "min" : "max"
            self.returns = returns
        }

        func stableOperands(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            [left, right].allSatisfy { operand in
                if operand.is(IntegerLiteralExprSyntax.self) {
                    return true
                }
                return operand.as(DeclReferenceExprSyntax.self)?.baseName.refersToImmutableLocalValue(
                    in: file, path: path, compilerArguments: arguments
                ) == true
            }
        }

        func verifies(type: String, contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = original.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<original.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            let prefix = returns ? "return Swift." : "Swift."
            let replacement = "\(prefix)\(extremum)(\(left.trimmedDescription), \(right.trimmedDescription))"
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let member = AbsolutePosition(utf8Offset: start + prefix.utf8.count)
            let token = Parser.parse(source: source).token(at: member)
            guard let proposed = token?.parent?.parent?.parent?.as(FunctionCallExprSyntax.self) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                guard token?.refersToStandardLibrarySymbol(
                    named: "\(extremum)(_:_:)", in: file, compilerArguments: args
                ) == true else { return false }
                let proposedTypes = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return proposedTypes[proposed] == type &&
                    proposed.arguments.allSatisfy { proposedTypes[$0.expression] == type }
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: TernaryExprSyntax) {
            if let candidate = Candidate(ExprSyntax(node), condition: node.condition, thenValue: node.thenExpression,
                                         elseValue: node.elseExpression, returns: false) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: IfExprSyntax) {
            guard let condition = node.conditions.onlyElement?.condition.as(ExprSyntax.self),
                  let tail = node.elseBody?.as(CodeBlockSyntax.self),
                  let first = branch(node.body), let second = branch(tail), first.returns == second.returns,
                  let candidate = Candidate(ExprSyntax(node), condition: condition, thenValue: first.value,
                                            elseValue: second.value, returns: first.returns) else { return }
            candidates.append(candidate)
        }

        private func branch(_ block: CodeBlockSyntax) -> (value: ExprSyntax, returns: Bool)? {
            guard let item = block.statements.onlyElement?.item else { return nil }
            if let statement = item.as(ReturnStmtSyntax.self), let expression = statement.expression {
                return (expression, true)
            }
            return item.as(ExprSyntax.self).map { ($0, false) }
        }
    }
}
