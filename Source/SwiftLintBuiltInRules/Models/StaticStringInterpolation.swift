import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Checks that inserting a static string's source text preserves the exact decoded UTF-8 bytes.
struct StaticStringInterpolation {
    private let interpolation: StandardStringInterpolation
    let isEmpty: Bool

    init?(_ literal: StringLiteralExprSyntax) {
        guard literal.openingQuote.tokenKind == .stringQuote, Self.hasOrdinaryContext(literal),
              let interpolation = StandardStringInterpolation(literal),
              let inner = interpolation.value.as(StringLiteralExprSyntax.self),
              inner.openingQuote.tokenKind == .stringQuote, let value = inner.representedLiteralValue,
              !interpolation.segment.tokens(viewMode: .sourceAccurate).contains(where: {
                  $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
              }) else { return nil }

        let before = literal.segments.prefix { $0.id != interpolation.segment.id }
        let after = literal.segments.dropFirst(before.count + 1)
        let prefix = before.compactMap { $0.as(StringSegmentSyntax.self)?.content.text }.joined()
        let suffix = after.compactMap { $0.as(StringSegmentSyntax.self)?.content.text }.joined()
        let insertion = inner.segments.compactMap { $0.as(StringSegmentSyntax.self)?.content.text }.joined()
        let pounds = literal.openingPounds?.text ?? ""
        guard let left = Self.decoded(prefix, pounds: pounds), let right = Self.decoded(suffix, pounds: pounds),
              let result = Self.decoded(prefix + insertion + suffix, pounds: pounds),
              result.utf8.elementsEqual((left + value + right).utf8) else { return nil }
        self.interpolation = interpolation
        isEmpty = value.isEmpty
    }

    static func positions(
        in file: SwiftLintFile,
        compilerArguments: [String],
        matchingEmpty: Bool
    ) -> [AbsolutePosition] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let candidates = visitor.candidates.filter { $0.isEmpty == matchingEmpty }
        guard candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let appends = StandardStringInterpolation.standardAppends(
            in: file, path: path, compilerArguments: compilerArguments
        )
        return candidates.compactMap { candidate in
            let match = candidate.interpolation
            guard match.resolvesStringValue(in: types, standardAppends: appends, path: path,
                                            compilerArguments: compilerArguments) else { return nil }
            return match.segment.backslash.positionAfterSkippingLeadingTrivia
        }
    }

    private static func decoded(_ content: String, pounds: String) -> String? {
        let source = pounds + "\"" + content + "\"" + pounds
        let tree = Parser.parse(source: source)
        guard !tree.hasError, let literal = tree.statements.onlyElement?.item.as(StringLiteralExprSyntax.self),
              literal.trimmedDescription.utf8.elementsEqual(source.utf8) else { return nil }
        return literal.representedLiteralValue
    }

    private static func hasOrdinaryContext(_ literal: StringLiteralExprSyntax) -> Bool {
        if let initializer = literal.parent?.as(InitializerClauseSyntax.self) {
            return initializer.parent?.is(PatternBindingSyntax.self) == true
        }
        if let assignment = literal.parent?.as(InfixOperatorExprSyntax.self) {
            return assignment.operator.is(AssignmentExprSyntax.self) && assignment.rightOperand.id == literal.id
        }
        if literal.parent?.is(ReturnStmtSyntax.self) == true {
            return true
        }
        return literal.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?.as(CodeBlockSyntax.self)?
            .parent?.is(FunctionDeclSyntax.self) == true
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [StaticStringInterpolation]()

        override func visitPost(_ node: StringLiteralExprSyntax) {
            if let candidate = StaticStringInterpolation(node) {
                candidates.append(candidate)
            }
        }
    }
}
