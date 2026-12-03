import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ExponentialNotationStyleRule: Rule {
    var configuration = ExponentialNotationStyleConfiguration()

    static let description = RuleDescription(
        identifier: "exponential_notation_style",
        name: "Exponential Notation Style",
        description: "Use the configured mantissa and exponent style for decimal exponential literals",
        rationale: """
            This optional project convention checks decimal floating-point literals written with `e` or `E`.
            The default `scientific` style requires a nonzero mantissa of at least 1 and less than 10.
            `engineering` requires a nonzero mantissa of at least 0.1 and less than 1000 and an exponent
            divisible by three. `integral` requires a nonzero integer mantissa written without a decimal point
            or trailing zero. Leading zeros and digit separators do not change these comparisons.

            Zero mantissas are accepted in every style, regardless of exponent. A zero exponent is accepted when
            the mantissa otherwise satisfies the selected style. Decimal literals without an exponent and
            hexadecimal `p`/`P` literals are not checked. This is a syntactic convention: the rule does not
            resolve literal types, compiler rounding, or domain-specific meaning, and does not change code.
            A project can select its own style and use SwiftLint directives for justified exceptions; scientific
            notation may be useful for small exponents. The default is a project convention, not a Swift mandate.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let n = 1.25e2",
            "let n = 00_1.25E+2",
            "let n = 0.0e1",
            "let n = 3.14e0",
            "let n = 12.5",
            "let n = 0x1.Ap4",
            "let n = 32e6".asExample(configuration: ["style": "engineering"]),
            "let n = 12e5".asExample(configuration: ["style": "integral"]),
        ]),
        triggeringExamples: #examples([
            "let n = ↓10e6",
            "let n = ↓0.3e4",
            "let n = ↓3.2e7".asExample(configuration: ["style": "engineering"]),
            "let n = ↓120e4".asExample(configuration: ["style": "integral"]),
        ])
    )
}

private extension ExponentialNotationStyleRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FloatLiteralExprSyntax) {
            guard !node.hasError, node.literal.presence == .present,
                  node.literal.previousToken(viewMode: .sourceAccurate)?.tokenKind != .period,
                  case let .floatLiteral(text) = node.literal.tokenKind,
                  let notation = DecimalNotation(text), !notation.matches(configuration.style) else { return }
            violations.append(node.literal.positionAfterSkippingLeadingTrivia)
        }
    }
}

private struct DecimalNotation {
    private let integer: [UInt8]
    private let fraction: [UInt8]?
    private let exponentModuloThree: Int

    init?(_ text: String) {
        let bytes = Array(text.utf8)
        guard !text.hasPrefix("0x"), !text.hasPrefix("0X"),
              let exponentIndex = bytes.firstIndex(where: { $0 == 101 || $0 == 69 }) else { return nil }
        let mantissa = bytes[..<exponentIndex].split(separator: 46, omittingEmptySubsequences: false)
        guard (1...2).contains(mantissa.count), let integer = Self.digits(mantissa[0]) else { return nil }
        let fraction: [UInt8]?
        if mantissa.count == 2 {
            guard let digits = Self.digits(mantissa[1]) else { return nil }
            fraction = digits
        } else {
            fraction = nil
        }
        var exponent = bytes[(exponentIndex + 1)...]
        if exponent.first == 43 || exponent.first == 45 {
            exponent = exponent.dropFirst()
        }
        guard let exponentDigits = Self.digits(exponent) else { return nil }
        self.integer = integer
        self.fraction = fraction
        exponentModuloThree = exponentDigits.reduce(0) { ($0 * 10 + Int($1 - 48)) % 3 }
    }

    func matches(_ style: ExponentialNotationStyleConfiguration.Style) -> Bool {
        let significantInteger = integer.drop(while: { $0 == 48 })
        if significantInteger.isEmpty, fraction?.allSatisfy({ $0 == 48 }) ?? true {
            return true
        }
        switch style {
        case .scientific:
            return significantInteger.count == 1
        case .engineering:
            let inRange = (1...3).contains(significantInteger.count) ||
                (significantInteger.isEmpty && (fraction?.first ?? 48) != 48)
            return inRange && exponentModuloThree == 0
        case .integral:
            return fraction == nil && integer.last != 48
        }
    }

    private static func digits(_ bytes: ArraySlice<UInt8>) -> [UInt8]? {
        guard let first = bytes.first, (48...57).contains(first),
              bytes.allSatisfy({ (48...57).contains($0) || $0 == 95 }) else { return nil }
        return bytes.filter { $0 != 95 }
    }
}
