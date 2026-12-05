import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct RangePatternContainsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "range_pattern_contains",
        name: "Range Pattern Contains",
        description: "Use contains to express an explicit membership check against a standard range",
        rationale: """
            Outside a pattern, `range.contains(value)` states the purpose of `range ~= value` directly.
            The analyzer checks that both calls select standard library behavior for the same range and
            bound type. Custom operators, specialized contains methods and switch patterns retain their
            own semantics.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ range: Range<Int>, _ n: Int) -> Bool { range.contains(n) }",
            "func f(_ n: Int) { switch n { case 1...3: break; default: break } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ range: Range<Int>, _ n: Int) -> Bool { range ↓~= n }",
            "func f(_ n: Int) -> Bool { (1...3) ↓~= n }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let root = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(root)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let bound = types[candidate.value], let range = types[candidate.range],
                  Self.rangeNames.contains(where: { range == "Swift.\($0)<\(bound)>" }),
                  types[candidate.node] == "Swift.Bool", candidate.operation.refersToStandardLibrarySymbol(
                      named: "~=(_:_:)", in: path, compilerArguments: compilerArguments
                  ), candidate.verifies(range: range, bound: bound, bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.operation.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static let rangeNames = [
        "Range",
        "ClosedRange",
        "PartialRangeFrom",
        "PartialRangeUpTo",
        "PartialRangeThrough",
    ]
}

private extension RangePatternContainsRule {
    struct Candidate {
        let node: InfixOperatorExprSyntax
        let operation: TokenSyntax

        var range: ExprSyntax { node.leftOperand }
        var value: ExprSyntax { node.rightOperand }

        init?(_ node: InfixOperatorExprSyntax) {
            guard let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator, token.text == "~=",
                  Self.isRangeOperand(node.leftOperand), Self.isValueOperand(node.rightOperand),
                  !node.hasError, node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.node = node
            operation = token
        }

        private static func isValueOperand(_ expression: ExprSyntax) -> Bool {
            expression.is(DeclReferenceExprSyntax.self) || expression.is(IntegerLiteralExprSyntax.self) ||
                expression.is(FloatLiteralExprSyntax.self) ||
                expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
        }

        private static func isRangeOperand(_ expression: ExprSyntax) -> Bool {
            if expression.is(DeclReferenceExprSyntax.self) {
                return true
            }
            if let tuple = expression.as(TupleExprSyntax.self), let item = tuple.elements.onlyElement,
               item.label == nil {
                return isRangeOperand(item.expression)
            }
            if let operation = expression.as(InfixOperatorExprSyntax.self),
               let token = operation.operator.as(BinaryOperatorExprSyntax.self)?.operator {
                return ["...", "..<"].contains(token.text) && isValueOperand(operation.leftOperand) &&
                    isValueOperand(operation.rightOperand)
            }
            if let operation = expression.as(PrefixOperatorExprSyntax.self) {
                return ["...", "..<"].contains(operation.operator.text) && isValueOperand(operation.expression)
            }
            if let operation = expression.as(PostfixOperatorExprSyntax.self) {
                return operation.operator.text == "..." && isValueOperand(operation.expression)
            }
            return false
        }

        private func symbols(_ expression: ExprSyntax, file: URL, args: [String]) -> [String]? {
            let references = expression.tokens(viewMode: .sourceAccurate).filter {
                switch $0.tokenKind {
                case .identifier, .binaryOperator, .prefixOperator, .postfixOperator: true
                default: false
                }
            }
            let identities = references.compactMap { token -> String? in
                let request = Request.cursorInfoWithoutSymbolGraph(
                    file: file.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
                )
                return (try? request.sendIfNotDisabled()).flatMap { $0["key.usr"] as? String }
            }
            return identities.count == references.count ? identities : nil
        }

        func verifies(range rangeType: String, bound: String, bytes: [UInt8], path: URL, args: [String]) -> Bool {
            let start = node.positionAfterSkippingLeadingTrivia.utf8Offset
            let extent = start..<node.endPositionBeforeTrailingTrivia.utf8Offset
            guard extent.upperBound <= bytes.count, let lhs = symbols(range, file: path, args: args),
                  let rhs = symbols(value, file: path, args: args) else { return false }
            let prefix = "(" + range.trimmedDescription + ")."
            var changed = bytes
            changed.replaceSubrange(extent, with: (prefix + "contains(" + value.trimmedDescription + ")").utf8)
            guard let source = String(bytes: changed, encoding: .utf8) else { return false }
            let tokenPosition = AbsolutePosition(utf8Offset: start + prefix.utf8.count)
            guard let token = Parser.parse(source: source).token(at: tokenPosition),
                  let member = token.parent?.parent?.as(MemberAccessExprSyntax.self), let base = member.base,
                  let call = member.parent?.as(FunctionCallExprSyntax.self), let arg = call.arguments.onlyElement
            else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[call] == "Swift.Bool" && types[base] == rangeType && types[arg.expression] == bound &&
                    token.refersToStandardLibrarySymbol(named: "contains(_:)", in: file, compilerArguments: args) &&
                    symbols(base, file: file, args: args) == lhs &&
                    symbols(arg.expression, file: file, args: args) == rhs
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visit(_: ExpressionPatternSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
