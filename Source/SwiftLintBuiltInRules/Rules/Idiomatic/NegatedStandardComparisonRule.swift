import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct NegatedStandardComparisonRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "negated_standard_comparison",
        name: "Negated Standard Comparison",
        description: "Use the opposite standard comparison in place of a negated equality or identity test",
        rationale: """
            `!(left === right)` can be written `left !== right` when both identity operators resolve to Swift.
            The same applies to equality tests on standard scalar types. The analyzer resolves the proposed
            operator in an isolated SourceKit editor because a project can overload the inverse independently.
            Ordering comparisons have different rules for unordered values such as NaN.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func same(_ a: AnyObject, _ b: AnyObject) -> Bool { a === b }",
            "func compare(_ a: Double, _ b: Double) -> Bool { !(a < b) }",
        ]),
        triggeringExamples: #examples([
            "func differ(_ a: AnyObject, _ b: AnyObject) -> Bool { ↓!(a === b) }",
            "func equal(_ a: String, _ b: String) -> Bool { ↓!(a != b) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard compilerArguments.contains(path.filepath) else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let contents = Array(file.contents.utf8)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let operands = candidate.comparableTypes(in: types),
                  candidate.negation.refersToStandardLibrarySymbol(
                      named: "!(_:)", in: path, compilerArguments: compilerArguments
                  ), candidate.comparison.refersToStandardLibrarySymbol(
                      named: "\(candidate.comparison.text)(_:_:)", in: path, compilerArguments: compilerArguments
                  ),
                  candidate.resolvesInverse(in: contents, path: path, arguments: compilerArguments, operands: operands)
            else { return nil }
            let position = candidate.negation.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension NegatedStandardComparisonRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: PrefixOperatorExprSyntax) {
            guard node.operator.text == "!", !node.hasError else { return }
            var expression = node.expression
            while let element = expression.as(TupleExprSyntax.self)?.elements.onlyElement,
                  element.label == nil, element.trailingComma == nil { expression = element.expression }
            guard let infix = expression.as(InfixOperatorExprSyntax.self),
                  let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  let inverse = Candidate.inverses[token.text] else { return }
            candidates.append(Candidate(negation: node.operator, comparison: token, left: infix.leftOperand,
                                        right: infix.rightOperand, inverse: inverse))
        }
    }

    struct Candidate {
        let negation: TokenSyntax
        let comparison: TokenSyntax
        let left: ExprSyntax
        let right: ExprSyntax
        let inverse: String

        static let inverses = ["===": "!==", "!==": "===", "==": "!=", "!=": "=="]
        private static let scalars: Set<String> = [
            "Swift.Bool", "Swift.String", "Swift.Character", "Swift.Float", "Swift.Double", "Swift.Int", "Swift.UInt",
            "Swift.Int8", "Swift.Int16", "Swift.Int32", "Swift.Int64", "Swift.Int128",
            "Swift.UInt8", "Swift.UInt16", "Swift.UInt32", "Swift.UInt64", "Swift.UInt128",
        ]

        func comparableTypes(in types: SourceKitExpressionTypes) -> [String]? {
            guard let lhs = types[left], let rhs = types[right] else { return nil }
            guard inverse.count == 3 || (lhs == rhs && Self.scalars.contains(lhs)) else { return nil }
            return [lhs, rhs]
        }

        func resolvesInverse(in contents: [UInt8], path: URL, arguments: [String], operands: [String]) -> Bool {
            let firstByte = comparison.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = firstByte..<comparison.endPositionBeforeTrailingTrivia.utf8Offset
            let start = negation.positionAfterSkippingLeadingTrivia.utf8Offset
            guard contents.indices.contains(start), contents[start] == 33, range.upperBound <= contents.count,
                  contents[range].elementsEqual(comparison.text.utf8) else { return false }
            var preview = contents
            // Both replacements preserve UTF-8 byte offsets, including the operand and diagnostic ranges.
            preview[start] = 32
            preview.replaceSubrange(range, with: inverse.utf8)
            let document = path.deletingLastPathComponent()
                .appending(path: UUID().uuidString, directoryHint: .isDirectory)
                .appending(path: path.lastPathComponent, directoryHint: .notDirectory)
            let updated = arguments.map { $0 == path.filepath ? document.filepath : $0 }
            guard let text = String(bytes: preview, encoding: .utf8) else { return false }
            let open = Request.customRequest(request: [
                "key.request": UID("source.request.editor.open"), "key.name": document.filepath,
                "key.sourcefile": document.filepath, "key.compilerargs": updated, "key.syntactic_only": 1,
                "key.enablesyntaxmap": 0, "key.enablesubstructure": 0, "key.enablesyntaxtree": 0,
                "key.sourcetext": text,
            ])
            guard (try? open.sendIfNotDisabled()) != nil else { return false }
            defer {
                _ = try? Request.customRequest(request: [
                    "key.request": UID("source.request.editor.close"), "key.name": document.filepath,
                ]).sendIfNotDisabled()
            }
            guard comparison.refersToStandardLibrarySymbol(
                named: "\(inverse)(_:_:)", in: document, compilerArguments: updated
            ) else { return false }
            let types = SourceKitExpressionTypes(file: document, compilerArguments: updated)
            return comparableTypes(in: types) == operands
        }
    }
}
