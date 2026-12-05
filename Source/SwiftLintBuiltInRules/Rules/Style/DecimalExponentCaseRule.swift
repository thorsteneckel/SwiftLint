import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DecimalExponentCaseRule: Rule {
    var configuration = DecimalExponentCaseConfiguration()

    static let description = RuleDescription(
        identifier: "decimal_exponent_case",
        name: "Decimal Exponent Case",
        description: "Use the configured exponent letter case in decimal float literals",
        rationale: """
            A project may choose lowercase `e` or uppercase `E` as its exponent spelling. This optional advisory
            checks decimal floating-point tokens with an exponent, including signed exponents, digit separators,
            and integer mantissas. Lowercase is the default; set `exponent_case` to `uppercase` for the other
            convention. Hexadecimal floating-point literals use `p` or `P` for a base-two exponent and are outside
            this check. The rule does not choose when exponential notation should be used and offers no automatic
            correction. Scientific or domain-specific notation may warrant project exceptions.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let n = 1.5e2",
            "let n = 0.0e0",
            "let n = 1.5E2".asExample(configuration: ["exponent_case": "uppercase"]),
            "let n = 1.5e+2",
            "let n = 1.5e-2",
            "let n = 1_0.5e2",
            "let n = 1.5e2_0",
            "let n = 1e2",
            "let n = 0x1.Ep2",
            "let n = 12.5",
            "let text = \"1.5E2\"",
            "// 1.5E2",
            "let n = 1.5E".asExample(excludeFromDocumentation: true),
            "let n = .5E2".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let n = 1.5↓E2",
            "let n = 0.0↓E0",
            "let n = 123.456↓E789",
            "let n = -1.5↓E2",
            "let n = 1.5↓E+2",
            "let n = 1.5↓E-2",
            "let n = 1_0.5↓E2",
            "let n = 1.5↓E2_0",
            "let n = 1↓E2",
            "let n = 1_↓E+2_0",
            "let n = 1...5↓E2",
            "let n = ...5↓E2",
            "let n = 1.5↓e2".asExample(configuration: ["exponent_case": "uppercase"]),
            "#if DEBUG\nlet a = 1.5↓E2\n#else\nlet b = 2.5↓E3\n#endif",
            "let emoji = \"😀\"; let n = 1.5↓E2".asExample(testWrappingInString: false),
        ])
    )
}

private extension DecimalExponentCaseRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FloatLiteralExprSyntax) {
            guard !node.hasError, node.literal.presence == .present,
                  node.literal.previousToken(viewMode: .sourceAccurate)?.tokenKind != .period,
                  case let .floatLiteral(text) = node.literal.tokenKind else { return }
            let bytes = Array(text.utf8)
            guard let exponentIndex = bytes.firstIndex(where: { $0 == 101 || $0 == 69 }) else { return }
            let components = bytes[..<exponentIndex].split(separator: 46, omittingEmptySubsequences: false)
            let exponentStart = exponentIndex + 1
            var exponent = bytes[exponentStart...]
            if exponent.first == 43 || exponent.first == 45 {
                exponent = exponent.dropFirst()
            }
            guard (1...2).contains(components.count), components.allSatisfy(isDecimalDigits),
                  isDecimalDigits(exponent) else { return }
            let expected: UInt8 = configuration.exponentCase == .lowercase ? 101 : 69
            guard bytes[exponentIndex] != expected else { return }
            violations.append(node.literal.positionAfterSkippingLeadingTrivia.advanced(by: exponentIndex))
        }

        private func isDecimalDigits(_ bytes: ArraySlice<UInt8>) -> Bool {
            guard let first = bytes.first, (48...57).contains(first) else { return false }
            return bytes.dropFirst().allSatisfy { (48...57).contains($0) || $0 == 95 }
        }
    }
}
