import SwiftLintCore
import SwiftSyntax

struct DecimalFloatingPointLiteralRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "decimal_floating_point_literal",
        name: "Decimal Floating-Point Literal",
        description: "For an exact decimal quantity, parse decimal text with an explicit locale or use integer units",
        rationale: """
            Foundation's floating-point literal initializer for Decimal receives a Double. A source literal
            can lose significant digits before Decimal receives it. When exact input matters, such as a
            contractual rate, parse the original text with a fixed locale, handle parse failure, or represent
            the quantity in integer units. Conversions from existing measurements can be appropriate.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc measure(_ value: Double) -> Decimal { Decimal(value) }",
            "import Foundation\nlet units = Decimal(150)",
            "let rate: Double = 0.1234567890123456789",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet rate = Decimal(↓0.1234567890123456789)",
            "import Foundation\nlet rate: Decimal = ↓0.1",
            "import Foundation\nlet rate: Decimal = .init(↓-0.1234567890123456789)",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.literals.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.literals.compactMap { literal in
            if !Self.isDecimal(types[literal]) {
                guard types[literal] == "Swift.Double", let (call, token) = Self.explicitInitializer(of: literal),
                      Self.isDecimal(types[call]),
                      let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments),
                      symbol.components.count == 3, Self.isDecimal(symbol.components.dropLast().joined(separator: ".")),
                      ["init(_:)", "init(floatLiteral:)"].contains(symbol.components[2]) else { return nil }
            }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: literal.positionAfterSkippingLeadingTrivia))
        }
    }

    private static func isDecimal(_ name: String?) -> Bool {
        name == "Foundation.Decimal" || name == "FoundationEssentials.Decimal"
    }

    private static func explicitInitializer(of expression: ExprSyntax) -> (FunctionCallExprSyntax, TokenSyntax)? {
        var current = expression
        while let tuple = current.parent?.parent?.parent?.as(TupleExprSyntax.self),
              let item = tuple.elements.onlyElement, item.expression == current, item.label == nil,
              item.trailingComma == nil {
            current = ExprSyntax(tuple)
        }
        guard let item = current.parent?.as(LabeledExprSyntax.self),
              let call = item.parent?.parent?.as(FunctionCallExprSyntax.self),
              call.arguments.count == 1, call.trailingClosure == nil else { return nil }
        if let label = item.label, label.text == "floatLiteral" {
            return (call, label)
        }
        guard item.label == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "init" else { return nil }
        return (call, member.declName.baseName)
    }
}

private extension DecimalFloatingPointLiteralRule {
    final class Visitor: SyntaxVisitor {
        var literals = [ExprSyntax]()

        override func visitPost(_ node: FloatLiteralExprSyntax) {
            if let prefix = node.parent?.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "-",
               prefix.operator.endPositionBeforeTrailingTrivia == node.positionAfterSkippingLeadingTrivia {
                literals.append(ExprSyntax(prefix))
            } else {
                literals.append(ExprSyntax(node))
            }
        }
    }
}
