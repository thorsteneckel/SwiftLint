import SwiftLintCore
import SwiftSyntax

struct ComputedFloatingPointEqualityRule: AnalyzerRule {
    var configuration = FloatEqualityConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "computed_floating_point_equality",
        name: "Computed Floating-Point Equality",
        description: "Review whether exact equality of computed floating-point values is required",
        rationale: """
            Floating-point arithmetic can round intermediate results. Two calculations of the same quantity
            can then compare unequal. Where approximate equality is intended, choose an absolute or relative
            tolerance from the precision and scale of the quantity. Exact comparisons can also be deliberate.

            The default profile reviews equality between two different arithmetic expressions. Set
            `check_fractional_literals` to also review comparisons with a finite fractional literal.
            Named sentinels, comparisons with zero, and identity checks such as `x == x` stay outside the rule.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func zero(_ x: Double) -> Bool { (x - 1) == 0 }",
            "func finite(_ x: Float) -> Bool { x + 1 != .infinity }",
            "func same(_ x: Double) -> Bool { x == x }",
        ]),
        triggeringExamples: #examples([
            "func equal(_ x: Double, _ y: Double) -> Bool { (x + y) ↓== x * 2 }",
            "func rate(_ x: Float) -> Bool { x / 10 ↓!= 0.3 }"
                .asExample(configuration: ["check_fractional_literals": true]),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(checkLiterals: configuration.checkFractionalLiterals)
        visitor.walk(tree)
        guard !visitor.comparisons.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.comparisons.compactMap { comparison in
            guard let type = types[comparison.left.expression], Self.floatTypes.contains(type),
                  type == types[comparison.right.expression],
                  [comparison.left, comparison.right].allSatisfy({ $0.hasOperandType(type, in: types) })
            else { return nil }
            let modules: Set<String> = type.hasSuffix(".CGFloat")
                ? ["Swift", "CoreFoundation", "Foundation"] : ["Swift"]
            guard comparison.operators.allSatisfy({ token in
                token.refersToSystemSymbol(named: token.text + "(_:_:)", inModules: modules, in: path,
                                           compilerArguments: compilerArguments)
            }) else { return nil }
            let position = comparison.equality.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private static let floatTypes: Set<String> = [
        "Swift.Float16",
        "Swift.Float",
        "Swift.Double",
        "Swift.Float80",
        "CoreFoundation.CGFloat",
        "Foundation.CGFloat",
    ]
}

private extension ComputedFloatingPointEqualityRule {
    struct Side {
        let expression: ExprSyntax
        let arithmetic: InfixOperatorExprSyntax?
        let token: TokenSyntax?
        let literalSpelling: String?

        init?(_ expr: ExprSyntax, checkLiterals: Bool) {
            var expr = expr
            while let tuple = expr.as(TupleExprSyntax.self), let item = tuple.elements.onlyElement,
                  item.label == nil, item.trailingComma == nil {
                expr = item.expression
            }
            expression = expr
            arithmetic = expr.as(InfixOperatorExprSyntax.self)
            token = arithmetic?.operator.as(BinaryOperatorExprSyntax.self)?.operator
            if let token {
                guard ["+", "-", "*", "/"].contains(token.text) else { return nil }
                literalSpelling = nil
            } else {
                let prefix = expr.as(PrefixOperatorExprSyntax.self)
                guard checkLiterals, prefix == nil || prefix?.operator.text == "-",
                      let literal = (prefix?.expression ?? expr).as(FloatLiteralExprSyntax.self) else { return nil }
                literalSpelling = literal.literal.text.filter { $0 != "_" }
            }
        }

        func hasOperandType(_ type: String, in types: SourceKitExpressionTypes) -> Bool {
            if let arithmetic {
                return types[arithmetic.leftOperand] == type && types[arithmetic.rightOperand] == type
            }
            guard let literalSpelling else { return false }
            switch type {
            case "Swift.Float16": return Self.isFractional(Float16(literalSpelling))
            case "Swift.Float", "Foundation.CGFloat", "CoreFoundation.CGFloat":
                return Self.isFractional(Float(literalSpelling))
            default: return Self.isFractional(Double(literalSpelling))
            }
        }

        private static func isFractional<T: BinaryFloatingPoint>(_ value: T?) -> Bool {
            guard let value else { return false }
            return value.isFinite && value.rounded() != value
        }
    }

    struct Comparison {
        let equality: TokenSyntax
        let left: Side
        let right: Side

        var operators: [TokenSyntax] { [equality, left.token, right.token].compactMap(\.self) }
    }

    final class Visitor: SyntaxVisitor {
        let checkLiterals: Bool
        var comparisons = [Comparison]()

        init(checkLiterals: Bool) {
            self.checkLiterals = checkLiterals
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard !node.hasError, let equality = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!="].contains(equality.text), let left = Side(node.leftOperand, checkLiterals: checkLiterals),
                  let right = Side(node.rightOperand, checkLiterals: checkLiterals),
                  left.token != nil || right.token != nil,
                  !left.expression.tokens(viewMode: .sourceAccurate).map(\.tokenKind)
                      .elementsEqual(right.expression.tokens(viewMode: .sourceAccurate).map(\.tokenKind))
            else { return }
            comparisons.append(Comparison(equality: equality, left: left, right: right))
        }
    }
}
