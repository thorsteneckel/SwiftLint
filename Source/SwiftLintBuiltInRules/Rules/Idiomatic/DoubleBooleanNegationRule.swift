import SwiftLintCore
import SwiftSyntax

struct DoubleBooleanNegationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "double_boolean_negation",
        name: "Double Boolean Negation",
        description: "Use the Boolean expression directly instead of applying two logical negations",
        rationale: """
            Applying the standard Boolean negation twice returns the original value. The analyzer resolves both
            operators and checks that the operand itself has type `Bool`, including type aliases. Simplifying a
            matching pair retains one evaluation of the operand. Custom negations can have different semantics.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func inverted(_ flag: Bool) -> Bool { !flag }",
            "func check(_ flag: Bool!) -> Bool { !(!flag) }",
        ]),
        triggeringExamples: #examples([
            "func check(_ flag: Bool) -> Bool { ↓!(!flag) }",
            "func check(_ check: () -> Bool) -> Bool { ↓!((!check())) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.pairs.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        var pairedInnerOperators = Set<SyntaxIdentifier>()
        return visitor.pairs.compactMap { pair in
            guard !pairedInnerOperators.contains(pair.outer.id), types[pair.operand] == "Swift.Bool",
                  [pair.outer, pair.inner].allSatisfy({ token in
                      token.refersToStandardLibrarySymbol(
                          named: "!(_:)", in: path, compilerArguments: compilerArguments
                      )
                  }) else { return nil }
            pairedInnerOperators.insert(pair.inner.id)
            let position = pair.outer.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension DoubleBooleanNegationRule {
    final class Visitor: SyntaxVisitor {
        var pairs = [(outer: TokenSyntax, inner: TokenSyntax, operand: ExprSyntax)]()

        override func visit(_ node: PrefixOperatorExprSyntax) -> SyntaxVisitorContinueKind {
            if node.operator.text == "!", let inner = node.expression.withoutGrouping.as(PrefixOperatorExprSyntax.self),
               inner.operator.text == "!" {
                pairs.append((node.operator, inner.operator, inner.expression.withoutGrouping))
            }
            return .visitChildren
        }
    }
}

private extension ExprSyntax {
    var withoutGrouping: ExprSyntax {
        var expression = self
        while let element = expression.as(TupleExprSyntax.self)?.elements.onlyElement,
              element.label == nil, element.trailingComma == nil {
            expression = element.expression
        }
        return expression
    }
}
