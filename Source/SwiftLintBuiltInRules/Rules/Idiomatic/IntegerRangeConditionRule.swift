import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct IntegerRangeConditionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "integer_range_condition",
        name: "Integer Range Condition",
        description: "Use a range to test an immutable integer against ordered, constant bounds",
        rationale: """
            A fixed inclusive lower bound and an inclusive or exclusive upper bound can form a Swift
            range. The analyzer verifies the two comparisons, the short-circuiting conjunction, the
            proposed range operator and contains method. Both reads must name one stable local integer.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ n: Int) -> Bool { n >= 4 && n < 1 }",
            "func f(_ n: Int, limit: Int) -> Bool { n >= 1 && n <= limit }",
        ]),
        triggeringExamples: #examples([
            "func f(_ n: Int) -> Bool { n >= 1 ↓&& n < 5 }",
            "func f(_ n: Int) -> Bool { n <= 5 ↓&& -1 <= n }",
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
            let operands = [candidate.lower.value, candidate.upper.value, candidate.upper.bound]
            guard let bound = types[candidate.lower.bound], Self.integerTypes.contains(bound),
                  operands.allSatisfy({ types[$0] == bound }),
                  types[candidate.node] == "Swift.Bool", candidate.isStandard(in: path, args: compilerArguments),
                  candidate.lower.name.refersToImmutableLocalValue(
                      in: file, path: path, compilerArguments: compilerArguments
                  ), let symbol = candidate.identity(candidate.lower.name, file: path, args: compilerArguments),
                  candidate.identity(candidate.upper.name, file: path, args: compilerArguments) == symbol,
                  candidate.verifies(bound: bound, symbol: symbol, contents: bytes, path: path, args: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.connective.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })
}

private extension IntegerRangeConditionRule {
    struct Bound {
        let value: ExprSyntax
        let name: TokenSyntax
        let bound: ExprSyntax
        let comparison: TokenSyntax
        let relation: String
        let number: Int64

        init?(_ expression: ExprSyntax) {
            guard let node = expression.as(InfixOperatorExprSyntax.self),
                  let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return nil }
            if let ref = node.leftOperand.as(DeclReferenceExprSyntax.self),
               let number = Self.number(node.rightOperand) {
                (value, name, bound) = (node.leftOperand, ref.baseName, node.rightOperand)
                (self.number, relation) = (number, token.text)
            } else if let ref = node.rightOperand.as(DeclReferenceExprSyntax.self),
                      let number = Self.number(node.leftOperand),
                      let inverse = ["<": ">", "<=": ">=", ">": "<", ">=": "<="][token.text] {
                (value, name, bound) = (node.rightOperand, ref.baseName, node.leftOperand)
                (self.number, relation) = (number, inverse)
            } else {
                return nil
            }
            comparison = token
        }

        private static func number(_ expression: ExprSyntax) -> Int64? {
            let negative = expression.as(PrefixOperatorExprSyntax.self)
            guard negative == nil || negative?.operator.text == "-",
                  let literal = (negative?.expression ?? expression).as(IntegerLiteralExprSyntax.self)
            else { return nil }
            let text = literal.literal.text.replacingOccurrences(of: "_", with: "")
            let (prefix, radix) = [("0x", 16), ("0b", 2), ("0o", 8)].first { text.hasPrefix($0.0) } ?? ("", 10)
            return Int64((negative == nil ? "" : "-") + text.dropFirst(prefix.count), radix: radix)
        }
    }

    struct Candidate {
        let node: InfixOperatorExprSyntax
        let connective: TokenSyntax
        let lower: Bound
        let upper: Bound

        init?(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "&&",
                  let lhs = Bound(node.leftOperand), let rhs = Bound(node.rightOperand),
                  !node.hasError, node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            (lower, upper) = lhs.relation == ">=" ? (lhs, rhs) : (rhs, lhs)
            guard lower.relation == ">=", ["<", "<="].contains(upper.relation), lower.number <= upper.number
            else { return nil }
            self.node = node
            connective = token
        }

        func isStandard(in path: URL, args: [String]) -> Bool {
            [lower.comparison, upper.comparison, connective].allSatisfy {
                $0.refersToStandardLibrarySymbol(named: $0.text + "(_:_:)", in: path, compilerArguments: args)
            }
        }

        func identity(_ token: TokenSyntax, file: URL, args: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: file.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).flatMap { SourceKittenDictionary($0).usr }
        }

        func verifies(bound: String, symbol: String, contents: [UInt8], path: URL, args: [String]) -> Bool {
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let extent = start..<node.endPositionBeforeTrailingTrivia.utf8Offset
            guard extent.upperBound <= contents.count else { return false }
            let spelling = upper.relation == "<" ? "..<" : "..."
            let rangeType = upper.relation == "<" ? "Swift.Range<\(bound)>" : "Swift.ClosedRange<\(bound)>"
            let bounds = [lower.bound.trimmedDescription, spelling, upper.bound.trimmedDescription]
            let rangeText = bounds.joined(separator: " ")
            let prefix = "(" + rangeText + ")."
            var bytes = contents
            bytes.replaceSubrange(extent, with: (prefix + "contains(" + lower.name.text + ")").utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let position = AbsolutePosition(utf8Offset: start + prefix.utf8.count)
            guard let token = Parser.parse(source: source).token(at: position),
                  let member = token.parent?.parent?.as(MemberAccessExprSyntax.self), let base = member.base,
                  let inner = base.as(TupleExprSyntax.self)?.elements.onlyElement?.expression,
                  let range = inner.as(SequenceExprSyntax.self),
                  let operation = range.elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator,
                  let call = member.parent?.as(FunctionCallExprSyntax.self),
                  let value = call.arguments.onlyElement?.expression,
                  let name = value.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[call] == "Swift.Bool" && types[base] == rangeType && types[value] == bound &&
                    identity(name, file: file, args: args) == symbol &&
                    operation.refersToStandardLibrarySymbol(
                        named: spelling + "(_:_:)", in: file, compilerArguments: args
                    ) &&
                    token.refersToStandardLibrarySymbol(named: "contains(_:)", in: file, compilerArguments: args)
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let candidate = Candidate(node) { candidates.append(candidate) }
        }
    }
}
