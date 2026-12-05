import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct OffsetRandomRangeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "offset_random_range",
        name: "Offset Random Range",
        description: "Pass the intended integer range directly to Int.random(in:)",
        rationale: """
            Adding or subtracting a constant translates every value of a uniform range by the same amount.
            Shifting both literal endpoints makes the intended values visible and preserves the open or closed
            upper endpoint. The analyzer checks the original and suggested operators and random method. It
            leaves explicit generators, dynamic bounds, potential overflows and wrapping arithmetic alone.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ offset: Int) -> Int { Int.random(in: 0...2) + offset }",
            "let value = Int.random(in: 10..<20)",
        ]),
        triggeringExamples: #examples([
            "let value = Int.random(in: 0..<4) ↓+ 10",
            "let value = 2 ↓+ Int.random(in: -4...2)",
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
            guard candidate.isStandard(types: types, path: path, arguments: compilerArguments),
                  candidate.verifiesReplacement(contents: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            let reason = "Draw from the shifted range directly with `\(candidate.replacement)`"
            let location = Location(file: file, position: candidate.operation.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension OffsetRandomRangeRule {
    struct Candidate {
        let node: InfixOperatorExprSyntax
        let operation: TokenSyntax
        let call: FunctionCallExprSyntax
        let typeName: TokenSyntax
        let random: TokenSyntax
        let bounds: InfixOperatorExprSyntax
        let rangeOperator: TokenSyntax
        let shift: ExprSyntax
        let lower: Int32
        let upper: Int32

        var replacement: String { "Int.random(in: \(lower) \(rangeOperator.text) \(upper))" }

        init?(_ node: InfixOperatorExprSyntax) {
            guard let operation = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["+", "-"].contains(operation.text) else { return nil }
            let call: FunctionCallExprSyntax
            let shift: ExprSyntax
            if let left = node.leftOperand.as(FunctionCallExprSyntax.self) {
                (call, shift) = (left, node.rightOperand)
            } else if operation.text == "+", let right = node.rightOperand.as(FunctionCallExprSyntax.self) {
                (call, shift) = (right, node.leftOperand)
            } else {
                return nil
            }
            guard let offset = shift.signedIntegerLiteralValue.flatMap(Int32.init(exactly:)), offset != 0,
                  call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  let typeName = member.base?.as(DeclReferenceExprSyntax.self)?.baseName, typeName.text == "Int",
                  member.declName.baseName.text == "random", let argument = call.arguments.onlyElement,
                  argument.label?.text == "in", let bounds = argument.expression.as(InfixOperatorExprSyntax.self),
                  let rangeOperator = bounds.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["...", "..<"].contains(rangeOperator.text),
                  let first = bounds.leftOperand.signedIntegerLiteralValue.flatMap(Int32.init(exactly:)),
                  let last = bounds.rightOperand.signedIntegerLiteralValue.flatMap(Int32.init(exactly:)),
                  first < last else { return nil }
            let delta = operation.text == "+" ? Int64(offset) : -Int64(offset)
            guard let lower = Int32(exactly: Int64(first) + delta),
                  let upper = Int32(exactly: Int64(last) + delta) else { return nil }
            self.node = node
            self.operation = operation
            self.call = call
            self.typeName = typeName
            random = member.declName.baseName
            self.bounds = bounds
            self.rangeOperator = rangeOperator
            self.shift = shift
            self.lower = lower
            self.upper = upper
        }

        func isStandard(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            let integer = "Swift.Int"
            guard types[node] == integer, types[call] == integer,
                  [bounds.leftOperand, bounds.rightOperand, shift].allSatisfy({ expression in
                      guard types[expression] == integer else { return false }
                      guard let prefix = expression.as(PrefixOperatorExprSyntax.self) else { return true }
                      return types[prefix.expression] == nil
                  }) else { return false }
            let tokens = [
                (typeName, "Int"),
                (random, "random(in:)"),
                (operation, operation.text + "(_:_:)"),
                (rangeOperator, rangeOperator.text + "(_:_:)"),
            ]
            return tokens.allSatisfy { token, name in
                token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
            }
        }

        func verifiesReplacement(contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<node.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let tree = Parser.parse(source: source)
            func token(after prefix: String) -> TokenSyntax? {
                tree.token(at: AbsolutePosition(utf8Offset: start + prefix.utf8.count))
            }
            let prefix = "Int.random(in: "
            let beforeOperator = prefix + String(lower) + " "
            let tokens = [
                (token(after: ""), "Int"),
                (token(after: "Int."), "random(in:)"),
                (token(after: beforeOperator), rangeOperator.text + "(_:_:)"),
            ]
            let upperStart = beforeOperator + rangeOperator.text + " "
            let endpoints = [(lower, prefix), (upper, upperStart)]
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard types[start..<(start + replacement.utf8.count)] == "Swift.Int",
                      endpoints.allSatisfy({ value, prefix in
                          let first = start + prefix.utf8.count
                          let end = first + String(value).utf8.count
                          return types[first..<end] == "Swift.Int" && (value >= 0 || types[(first + 1)..<end] == nil)
                      }) else { return false }
                return tokens.allSatisfy { token, name in
                    token?.refersToStandardLibrarySymbol(named: name, in: file, compilerArguments: args) == true
                }
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
