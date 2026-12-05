import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DigitsWithoutBasePrefixRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "digits_without_base_prefix",
        name: "Digits Without Base Prefix",
        description: "Format unsigned integer digits directly when a base prefix is immediately discarded",
        rationale: """
            Swift.String(value, radix:uppercase:) produces octal or hexadecimal digits with no prefix.
            When Foundation first adds a prefix and the caller discards exactly that prefix, use the direct
            result. Alternate-form printf conversions omit the hexadecimal prefix for zero and emit just
            one zero for octal zero. The analyzer therefore requires a proven nonzero value in those cases.
            Width, precision, signs, locale and different argument widths may change the output.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func digits(_ value: UInt32) -> String {
                String(value, radix: 16)
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func digits(_ value: UInt32) -> String {
                ↓String(String(format: "0x%x", value).dropFirst(2))
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let candidates = FoundationFormatLiteralCall.candidates(in: file).compactMap(Candidate.init)
        guard !candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let constants = Constants(viewMode: .sourceAccurate)
        if candidates.contains(where: \.alternate) {
            constants.walk(file.syntaxTree)
        }
        return candidates.compactMap { candidate in
            guard candidate.matches(types, constants: constants.values, file: file, path: path,
                                    arguments: compilerArguments) else { return nil }
            let position = candidate.outer.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension DigitsWithoutBasePrefixRule {
    final class Constants: SyntaxVisitor {
        var values = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) { values.record(node) }
    }

    struct Candidate {
        let format: FoundationFormatLiteralCall
        let outer: FunctionCallExprSyntax
        let wrapperName: TokenSyntax
        let dropName: TokenSyntax
        let value: ExprSyntax
        let valueName: TokenSyntax
        let alternate: Bool
        let wide: Bool
        let radix: Int
        let uppercase: Bool

        init?(_ format: FoundationFormatLiteralCall) {
            guard let argument = format.arguments.onlyElement, argument.label == nil,
                  let name = argument.expression.as(DeclReferenceExprSyntax.self)?.baseName,
                  let inner = argument.parent?.parent?.as(FunctionCallExprSyntax.self),
                  let drop = inner.parent?.as(MemberAccessExprSyntax.self), drop.declName.baseName.text == "dropFirst",
                  let call = drop.parent?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let count = call.arguments.onlyElement, count.label == nil,
                  let amount = count.expression.as(IntegerLiteralExprSyntax.self)?.literal.text,
                  let container = call.parent?.as(LabeledExprSyntax.self), container.label == nil,
                  let wrapper = container.parent?.parent?.as(FunctionCallExprSyntax.self),
                  wrapper.arguments.count == 1, wrapper.trailingClosure == nil,
                  let wrapperName = wrapper.calledExpression.lastToken(viewMode: .sourceAccurate),
                  ["String", "init"].contains(wrapperName.text),
                  let specifier = format.literal.last, "xoX".contains(specifier) else { return nil }
            let digits = specifier == "o" ? 8 : 16
            let length = format.literal.dropLast().hasSuffix("ll") ? "ll" : ""
            let prefix = format.literal.dropLast(1 + length.count)
            let alternate = prefix == "%#"
            let explicit = digits == 8 ? ["0o%", "0O%"] : ["0x%", "0X%"]
            guard alternate || explicit.contains(String(prefix)),
                  amount == (alternate && digits == 8 ? "1" : "2") else { return nil }
            self.format = format
            outer = wrapper
            self.wrapperName = wrapperName
            dropName = drop.declName.baseName
            value = argument.expression
            valueName = name
            self.alternate = alternate
            wide = !length.isEmpty
            radix = digits
            uppercase = specifier == "X"
        }

        func matches(
            _ types: SourceKitExpressionTypes,
            constants: FileLocalConstants,
            file: SwiftLintFile,
            path: URL,
            arguments: [String]
        ) -> Bool {
            let allowed = wide ? ["Swift.UInt64"] : ["Swift.UInt8", "Swift.UInt16", "Swift.UInt32"]
            guard let type = types[value], allowed.contains(type),
                  format.resolvesToFoundation(in: file, compilerArguments: arguments),
                  symbols(at: wrapperName.positionAfterSkippingLeadingTrivia, in: path, arguments: arguments)
                    .contains("s:SSySSSshcfc"),
                  symbols(at: dropName.positionAfterSkippingLeadingTrivia, in: path, arguments: arguments)
                    .contains("s:SlsE9dropFirsty11SubSequenceQzSiF::SYNTHESIZED::s:SS") else { return false }
            if alternate {
                var visited = Set<Int>()
                guard let literal = constants.value(of: value, in: path, arguments: arguments, visited: &visited)?
                    .as(IntegerLiteralExprSyntax.self)?.literal.text,
                    let number = UInt64(literal.replacingOccurrences(of: "_", with: "")), number > 0 else {
                    return false
                }
            }
            return verifiesReplacement(in: file, path: path, arguments: arguments)
        }

        private func verifiesReplacement(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let position = outer.positionAfterSkippingLeadingTrivia
            let range = position.utf8Offset..<outer.endPositionBeforeTrailingTrivia.utf8Offset
            let prefix = "Swift.String("
            let replacement = "\(prefix)\(valueName.text), radix: \(radix), uppercase: \(uppercase))"
            var bytes = Array(file.contents.utf8)
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let original = symbols(at: valueName.positionAfterSkippingLeadingTrivia, in: path, arguments: arguments)
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let name = position.advanced(by: "Swift.".utf8.count)
                let constructor = symbols(at: name, in: virtual, arguments: inputs)
                let argument = symbols(at: position.advanced(by: prefix.utf8.count), in: virtual, arguments: inputs)
                return constructor.contains("s:SS_5radix9uppercaseSSx_SiSbtcSzRzlufc") &&
                    !argument.isDisjoint(with: original)
            }
        }

        private func symbols(at position: AbsolutePosition, in path: URL, arguments: [String]) -> Set<String> {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled() else { return [] }
            let symbol = SourceKittenDictionary(info)
            return Set(([symbol] + symbol.secondarySymbols).compactMap(\.symbolIdentifier))
        }
    }
}
