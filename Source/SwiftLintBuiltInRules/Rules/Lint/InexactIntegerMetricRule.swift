import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InexactIntegerMetricRule: AnalyzerRule {
    var configuration = InexactIntegerMetricConfiguration()

    private static let config = ["exact_arguments": [["function": "main.record(count:)", "label": "count"]]]
    private static let function = "func record(count: Float) {}\n"

    static let description = RuleDescription(
        identifier: "inexact_integer_metric",
        name: "Inexact Integer Metric",
        description: "Preserve the exact integer value passed to a configured Float or Double metric",
        rationale: """
            Configure `exact_arguments` with the qualified function and external argument label
            (`_` for an unlabeled argument). The analyzer checks explicit conversions of integer
            literals and immutable local constants up to 128 bits. For example, `Float(16_777_217)`
            rounds a count down to 16,777,216. A `Double` at the same value still preserves it.

            Direct contextual literals are left to the compiler's representability diagnostic.
            Fractional measurements, dynamic integers, and unconfigured arguments are outside this policy.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            (function + "record(count: Float(16_777_216))").asExample(configuration: config),
        ],
        triggeringExamples: [
            (function + "record(count: ↓Float(16_777_217))").asExample(configuration: config),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let arguments = Dictionary(grouping: configuration.exactArguments, by: \.function)
        guard !arguments.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let resolver = Resolver(path: path, arguments: compilerArguments, constants: visitor.constants, types: types)
        var violations = [StyleViolation]()
        for call in visitor.calls {
            guard let name = Self.callee(call), let symbol = resolver.path(of: name),
                  let slots = arguments[symbol] else { continue }
            for item in call.arguments where slots.contains(where: { $0.label == (item.label?.text ?? "_") }) {
                guard resolver.losesPrecision(item.expression) else { continue }
                let location = Location(file: file, position: item.expression.positionAfterSkippingLeadingTrivia)
                violations.append(StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                                 location: location))
            }
        }
        return violations
    }

    private static func callee(_ call: FunctionCallExprSyntax) -> TokenSyntax? {
        call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
            call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if node.arguments.contains(where: {
                $0.expression.is(FunctionCallExprSyntax.self) || $0.expression.is(DeclReferenceExprSyntax.self)
            }) {
                calls.append(node)
            }
        }
    }
}

private extension InexactIntegerMetricRule {
    struct Resolver {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants
        let types: SourceKitExpressionTypes

        func path(of token: TokenSyntax) -> String? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments)?.components.joined(separator: ".")
        }

        func losesPrecision(_ expression: ExprSyntax) -> Bool {
            var visited = Set<Int>()
            guard let source = constants.value(of: expression, in: path, arguments: arguments, visited: &visited),
                  let call = source.as(FunctionCallExprSyntax.self), let name = callee(call),
                  let argument = call.arguments.onlyElement, argument.label == nil,
                  let selected = symbol(name),
                  let precision = precision(of: call, selected: selected, input: argument.expression),
                  let value = constants.value(of: argument.expression, in: path,
                                              arguments: arguments, visited: &visited),
                  let literal = integer(in: value), let bits = Self.significantBits(literal.literal.text)
            else { return false }
            return bits > precision
        }

        private func precision(
            of call: FunctionCallExprSyntax, selected: SourceKittenDictionary, input: ExprSyntax
        ) -> Int? {
            let nominal = ["s:Sf": "Swift.Float", "s:Sd": "Swift.Double"]
            let result = types[call] ?? selected.symbolIdentifier.flatMap { nominal[$0] }
            guard let result, ["Swift.Float", "Swift.Double"].contains(result) else { return nil }
            let standard = ([selected] + selected.secondarySymbols).contains {
                $0.moduleName == "Swift" && $0.name == "init(_:)"
            }
            let literalConversion = selected.symbolIdentifier.flatMap { nominal[$0] } == result
                && types[input] == result
            guard literalConversion || (standard && (isInteger(types[input]) || isIntegerInput(input)))
            else { return nil }
            return result == "Swift.Float" ? 24 : 53
        }

        private func isIntegerInput(_ expression: ExprSyntax) -> Bool {
            guard let conversion = expression.as(FunctionCallExprSyntax.self),
                  let operand = conversion.arguments.onlyElement?.expression else { return false }
            return isInteger(types[operand]) && types[conversion] == nil
        }

        private func isInteger(_ type: String?) -> Bool {
            guard let type else { return false }
            return ["Int", "UInt"].contains { prefix in
                ["", "8", "16", "32", "64", "128"].contains { type == "Swift." + prefix + $0 }
            }
        }

        private func integer(in expression: ExprSyntax) -> IntegerLiteralExprSyntax? {
            var value = expression
            if let call = value.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
               argument.label == nil, isInteger(types[argument.expression]), types[call] == nil {
                // SourceKit elides a standard integer literal conversion and assigns its type to the literal.
                value = argument.expression
            }
            if let prefix = value.as(PrefixOperatorExprSyntax.self) {
                guard ["-", "+"].contains(prefix.operator.text),
                      symbol(prefix.operator)?.moduleName == "Swift" else { return nil }
                value = prefix.expression
            }
            return value.as(IntegerLiteralExprSyntax.self)
        }

        private func symbol(_ token: TokenSyntax) -> SourceKittenDictionary? {
            let cursor = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            return (try? cursor.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }

        /// Counts the bits between the first and last set bits, across all standard Swift integer widths.
        static func significantBits(_ spelling: String) -> Int? {
            let compact = spelling.replacingOccurrences(of: "_", with: "")
            let (prefix, radix) = [("0x", 16), ("0b", 2), ("0o", 8)].first { compact.hasPrefix($0.0) } ?? ("", 10)
            var limbs = Array(repeating: UInt32(0), count: 4)
            let digits = compact.dropFirst(prefix.count)
            guard !digits.isEmpty else { return nil }
            for digit in digits {
                guard let value = digit.hexDigitValue, value < radix else { return nil }
                var carry = UInt64(value)
                for index in limbs.indices {
                    let product = UInt64(limbs[index]) * UInt64(radix) + carry
                    limbs[index] = UInt32(truncatingIfNeeded: product)
                    carry = product >> UInt32.bitWidth
                }
                guard carry == 0 else { return nil }
            }
            guard let top = limbs.lastIndex(where: { $0 != 0 }), let bottom = limbs.firstIndex(where: { $0 != 0 })
            else { return 0 }
            return (top - bottom + 1) * UInt32.bitWidth - limbs[top].leadingZeroBitCount -
                limbs[bottom].trailingZeroBitCount
        }
    }
}
