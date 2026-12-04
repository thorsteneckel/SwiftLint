import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantDecimalLiteralConversionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_decimal_literal_conversion",
        name: "Redundant Decimal Literal Conversion",
        description: "Pass the literal directly to the Foundation Decimal initializer",
        rationale: """
            An integer literal can initialize Decimal directly when the value fits both the original integer
            type and Swift's integer literal input on supported platforms. A string literal can be passed
            directly to the same failable Decimal parser. Preserve the locale and handle parse failure.
            The analyzer checks the proposed expression with the compiler. Conversions through Double,
            measured values and user-defined conversions can have different results.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet value = Decimal(Double(0.1))",
            "import Foundation\nfunc amount(_ n: UInt64) -> Decimal { Decimal(n) }",
            "import Foundation\nlet value = Decimal(string: \"12.5\")",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet value = Decimal(↓Int8(12))",
            "import Foundation\nlet value = Decimal(string: ↓String(\"12.5\"), locale: .current)",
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
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard candidate.isRedundant(in: path, bytes: bytes, arguments: compilerArguments, types: types)
            else { return nil }
            let position = candidate.inner.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension RedundantDecimalLiteralConversionRule {
    struct Candidate {
        let outer: FunctionCallExprSyntax
        let outerToken: TokenSyntax
        let inner: FunctionCallExprSyntax
        let innerToken: TokenSyntax
        let literal: ExprSyntax
        let stringLabel: TokenSyntax?

        func isRedundant(in path: URL, bytes: [UInt8], arguments: [String], types: SourceKitExpressionTypes) -> Bool {
            let input = "Swift." + innerToken.text
            guard types[literal] == input, types[inner] == nil,
                  ResolvedSymbolPath(at: innerToken, in: path, compilerArguments: arguments)?.components ==
                    ["Swift", innerToken.text] else { return false }
            guard let proposed = removingWrapper(from: bytes) else { return false }
            if let stringLabel {
                guard isDecimalParser(at: stringLabel, file: path, arguments: arguments) else { return false }
                return SourceKitEditorPreview.verify(
                    proposed, replacing: path, compilerArguments: arguments
                ) { file, args in
                    SourceKitExpressionTypes(file: file, compilerArguments: args)[literal] == input &&
                        isDecimalParser(at: stringLabel, file: file, arguments: args)
                }
            }
            guard let decimalType = types[outer],
                  ["Foundation.Decimal", "FoundationEssentials.Decimal"].contains(decimalType),
                  safeIntegerValue, usesFoundationIntegerInitializer(in: path, bytes: bytes, arguments: arguments)
            else { return false }
            return SourceKitEditorPreview.verify(
                proposed, replacing: path, compilerArguments: arguments
            ) { file, args in
                SourceKitExpressionTypes(file: file, compilerArguments: args)[literal] == decimalType
            }
        }

        private func isDecimalParser(at label: TokenSyntax, file: URL, arguments: [String]) -> Bool {
            guard let path = ResolvedSymbolPath(at: label, in: file, compilerArguments: arguments)?.components,
                  path.count == 3, ["Foundation", "FoundationEssentials"].contains(path[0]) else { return false }
            return path[1] == "Decimal" && path[2] == "init(string:locale:)"
        }

        private func usesFoundationIntegerInitializer(in path: URL, bytes: [UInt8], arguments: [String]) -> Bool {
            if outerToken.text == "init" {
                return isSystemInitializer(at: outerToken.positionAfterSkippingLeadingTrivia.utf8Offset,
                                           file: path, arguments: arguments)
            }
            guard let type = ResolvedSymbolPath(at: outerToken, in: path, compilerArguments: arguments)?.components,
                  type == ["Foundation", "Decimal"] || type == ["FoundationEssentials", "Decimal"] else { return false }
            // SourceKit points at the type for T(...). Spell T.init(...) to inspect the selected overload.
            let offset = outer.calledExpression.endPositionBeforeTrailingTrivia.utf8Offset
            var spelled = bytes
            spelled.insert(contentsOf: ".init".utf8, at: offset)
            guard let source = String(bytes: spelled, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
                isSystemInitializer(at: offset + 1, file: file, arguments: args)
            }
        }

        private func isSystemInitializer(at offset: Int, file: URL, arguments: [String]) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: file.filepath, offset: ByteCount(offset), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
                  let module = info["key.modulename"] as? String else { return false }
            return ["Foundation", "FoundationEssentials"].contains(module) &&
                info["key.name"]?.isEqualTo("init(_:)") == true
        }

        private var safeIntegerValue: Bool {
            let prefix = literal.as(PrefixOperatorExprSyntax.self)
            if let prefix,
               prefix.operator.endPositionBeforeTrailingTrivia != prefix.expression.positionAfterSkippingLeadingTrivia {
                return false
            }
            let magnitude = (prefix?.expression ?? literal).as(IntegerLiteralExprSyntax.self)
            guard let spelling = magnitude?.literal.text else { return false }
            let digits = spelling.lowercased().filter { $0 != "_" }
            let base = [("0x", 16), ("0b", 2), ("0o", 8)].first { digits.hasPrefix($0.0) }
            let magnitudeDigits = digits.dropFirst(base == nil ? 0 : 2)
            guard let unsigned = Int64(magnitudeDigits, radix: base?.1 ?? 10) else { return false }
            let value = prefix == nil ? unsigned : -unsigned
            guard Int32(exactly: value) != nil else { return false }
            switch innerToken.text {
            case "Int8": return Int8(exactly: value) != nil
            case "UInt8": return UInt8(exactly: value) != nil
            case "Int16": return Int16(exactly: value) != nil
            case "UInt16": return UInt16(exactly: value) != nil
            case "UInt", "UInt32", "UInt64": return value >= 0
            case "Int", "Int32", "Int64": return true
            default: return false
            }
        }

        private func removingWrapper(from bytes: [UInt8]) -> String? {
            var result = bytes
            let operand = literal.positionAfterSkippingLeadingTrivia..<literal.endPositionBeforeTrailingTrivia
            for token in inner.tokens(viewMode: .sourceAccurate) {
                let start = token.positionAfterSkippingLeadingTrivia
                guard !operand.contains(start) else { continue }
                let range = start.utf8Offset..<token.endPositionBeforeTrailingTrivia.utf8Offset
                result.replaceSubrange(range, with: repeatElement(32, count: range.count))
            }
            return String(bytes: result, encoding: .utf8)
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, let first = node.arguments.first,
                  let inner = first.expression.as(FunctionCallExprSyntax.self), let item = inner.arguments.onlyElement,
                  item.label == nil, inner.trailingClosure == nil, let innerToken = calleeToken(inner),
                  let outerToken = calleeToken(node) else { return }
            if first.label?.text == "string" {
                guard innerToken.text == "String", let string = item.expression.as(StringLiteralExprSyntax.self),
                      string.segments.allSatisfy({ $0.is(StringSegmentSyntax.self) }) else { return }
            } else {
                guard first.label == nil, node.arguments.count == 1, innerToken.text.contains("Int"),
                      item.expression.is(IntegerLiteralExprSyntax.self) ||
                        item.expression.as(PrefixOperatorExprSyntax.self)?.operator.text == "-" else { return }
            }
            candidates.append(Candidate(outer: node, outerToken: outerToken, inner: inner, innerToken: innerToken,
                                        literal: item.expression, stringLabel: first.label))
        }

        private func calleeToken(_ call: FunctionCallExprSyntax) -> TokenSyntax? {
            call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        }
    }
}
