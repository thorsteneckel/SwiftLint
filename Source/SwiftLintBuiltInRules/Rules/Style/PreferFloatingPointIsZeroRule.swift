import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct PreferFloatingPointIsZeroRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_floating_point_is_zero",
        name: "Prefer Floating-Point isZero",
        description: "Use isZero for an equality test against zero on a Float or Double",
        rationale: """
            Both signed zeros compare equal to zero and satisfy isZero. The property is false for NaN and infinity.
            For a standard-library Float or Double value, use value.isZero for an equality test and !value.isZero
            for an inequality test. The analyzer checks the types of both operands and resolves the comparison
            operator and the suggested property at the use site.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "func test(_ x: Float) -> Bool { x.isZero }",
            "func test(_ x: Double) -> Bool { !x.isZero }",
            "func test(_ x: Double) -> Bool { x < 0 }",
            "func test(_ x: Float) -> Bool { x == -0.0 }",
            "func test(_ x: Int) -> Bool { x == 0 }",
            "func test(_ x: Double) -> Bool { x == 1e-100 }",
            "func test(_ x: Double) -> Bool { x == 0x0e99 }",
            "func test(_ x: Double?) -> Bool { x == 0 }",
            "extension Double { var isZero: Bool { false } }; func test(_ x: Double) -> Bool { x == 0 }",
        ]),
        triggeringExamples: #examples([
            "func test(_ x: Double) -> Bool { x ↓== 0 }",
            "func test(_ x: Float) -> Bool { 0.0 ↓!= x }",
            "func test(_ x: Double) -> Bool { x ↓== 0x0.0p+2 }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.comparisons)
        guard !candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.compactMap { comparison in
            guard let type = types[comparison.leftOperand], type == types[comparison.rightOperand],
                  ["Swift.Float", "Swift.Double"].contains(type),
                  let token = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  token.refersToStandardLibrarySymbol(named: token.text + "(_:_:)", in: path,
                                                      compilerArguments: compilerArguments),
                  comparison.hasStandardZeroProperty(in: file, compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var comparisons = [InfixOperatorExprSyntax]()

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard !node.hasError, let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["==", "!="].contains(token.text) else { return }
            let left = node.leftOperand.unparenthesizedOperand
            let right = node.rightOperand.unparenthesizedOperand
            if (left.isUnsignedZeroLiteral && !right.isNumericLiteral) ||
                (right.isUnsignedZeroLiteral && !left.isNumericLiteral) {
                comparisons.append(node)
            }
        }
    }
}

private extension InfixOperatorExprSyntax {
    func hasStandardZeroProperty(in file: SwiftLintFile, compilerArguments: [String]) -> Bool {
        guard let path = file.path else { return false }
        let receiver = leftOperand.unparenthesizedOperand.isUnsignedZeroLiteral ? rightOperand : leftOperand
        let memberAccess = "(" + receiver.trimmedDescription + ")."
        let start = positionAfterSkippingLeadingTrivia.utf8Offset
        let end = endPositionBeforeTrailingTrivia.utf8Offset
        var contents = file.contents
        let bytes = contents.utf8
        guard let lowerBound = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upperBound = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex)
        else { return false }
        contents.replaceSubrange(lowerBound..<upperBound, with: memberAccess)
        let request = Request.codeCompletionRequest(file: path.filepath, contents: contents,
                                                    offset: ByteCount(start + memberAccess.utf8.count),
                                                    arguments: compilerArguments)
        guard let response = try? request.sendIfNotDisabled(),
              let items = response["key.results"] as? [[String: any SourceKitRepresentable]] else { return false }
        let matches = items.filter { $0["key.name"]?.isEqualTo("isZero") == true }
        return !matches.isEmpty && matches.allSatisfy {
            $0["key.modulename"]?.isEqualTo("Swift") == true && $0["key.is_system"]?.isEqualTo(true) == true &&
                $0["key.kind"]?.isEqualTo("source.lang.swift.decl.var.instance") == true
        }
    }
}

private extension ExprSyntax {
    var unparenthesizedOperand: ExprSyntax {
        guard let element = `as`(TupleExprSyntax.self)?.elements.onlyElement,
              element.label == nil, element.trailingComma == nil else { return self }
        return element.expression.unparenthesizedOperand
    }

    var isNumericLiteral: Bool {
        if let prefix = `as`(PrefixOperatorExprSyntax.self), ["+", "-"].contains(prefix.operator.text) {
            return prefix.expression.unparenthesizedOperand.isNumericLiteral
        }
        return `is`(IntegerLiteralExprSyntax.self) || `is`(FloatLiteralExprSyntax.self)
    }

    var isUnsignedZeroLiteral: Bool {
        guard let literal = `as`(IntegerLiteralExprSyntax.self)?.literal ?? `as`(FloatLiteralExprSyntax.self)?.literal
        else { return false }
        let digits = literal.text.lowercased().filter { $0 != "_" }
        let hexadecimal = digits.hasPrefix("0x")
        let radixPrefix = hexadecimal || digits.hasPrefix("0o") || digits.hasPrefix("0b")
        let significand = digits.dropFirst(radixPrefix ? 2 : 0).prefix { $0 != (hexadecimal ? "p" : "e") }
        return significand.contains("0") && significand.allSatisfy { $0 == "0" || $0 == "." }
    }
}
