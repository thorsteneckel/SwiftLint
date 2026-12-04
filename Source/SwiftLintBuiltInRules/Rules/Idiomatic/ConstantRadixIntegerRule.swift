import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ConstantRadixIntegerRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "constant_radix_integer",
        name: "Constant Radix Integer",
        description: "Use a typed optional integer literal for a constant binary, octal or hexadecimal conversion",
        rationale: """
            Parsing known digits with a literal radix does the same work every time. The analyzer checks
            the selected standard initializer, signed bounds and the target word size, then type-checks
            a replacement that retains the optional result. Invalid or overflowing digits may intentionally
            test parser failure and are preserved.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            #"func f() -> UInt8? { UInt8("100", radix: 16) }"#,
            #"func f(_ digits: String) -> Int? { Int(digits, radix: 2) }"#,
        ]),
        triggeringExamples: #examples([
            #"func f() -> Int? { ↓Int("ff", radix: 16) }"#,
            #"func f() -> Int8? { ↓Int8("-80", radix: 16) }"#,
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
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let input = candidate.call.arguments.first, types[input.expression] == "Swift.String",
                  let result = types[candidate.call], result.hasPrefix("Swift.Optional<Swift."), result.hasSuffix(">"),
                  let constructor = Self.symbol(at: candidate.name.positionAfterSkippingLeadingTrivia,
                                                in: path, arguments: compilerArguments),
                  ([constructor] + constructor.secondarySymbols).contains(where: \.isStandardRadixInitializer)
            else { return nil }
            let type = String(result.dropFirst("Swift.Optional<Swift.".count).dropLast())
            guard let value = RadixIntegerLiteral(text: candidate.text, radix: candidate.radix, type: type,
                                                  compilerArguments: compilerArguments) else { return nil }
            let replacement = "\(result).some(\(value.source))"
            guard candidate.verifies(replacement, result: result, contents: bytes, path: path,
                                     compilerArguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.call.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Use `\(replacement)` to preserve the optional value")
        }
    }

    private static func symbol(
        at position: AbsolutePosition,
        in file: URL,
        arguments: [String]
    ) -> SourceKittenDictionary? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: file.filepath, offset: ByteCount(position.utf8Offset), arguments: arguments
        )
        return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
    }
}

private extension ConstantRadixIntegerRule {
    struct Candidate {
        let call: FunctionCallExprSyntax
        let name: TokenSyntax
        let text: String
        let radix: Int

        func verifies(
            _ replacement: String,
            result: String,
            contents: [UInt8],
            path: URL,
            compilerArguments: [String]
        ) -> Bool {
            let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
            let range = start..<call.endPositionBeforeTrailingTrivia.utf8Offset
            guard range.upperBound <= contents.count else { return false }
            var bytes = contents
            bytes.replaceSubrange(range, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            let position = AbsolutePosition(utf8Offset: start + result.utf8.count + 1)
            guard let proposed = Parser.parse(source: source).token(at: position)?.parent?.parent?.parent?
                .as(FunctionCallExprSyntax.self) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: compilerArguments) {
                let symbol = ConstantRadixIntegerRule.symbol(at: position, in: $0, arguments: $1)
                guard symbol?.symbolIdentifier == "s:Sq4someyxSgxcABmlF"
                else { return false }
                return SourceKitExpressionTypes(file: $0, compilerArguments: $1)[proposed] == result
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, node.arguments.count == 2,
                  let digits = node.arguments.first, digits.label == nil,
                  let text = digits.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let base = node.arguments.last, base.label?.text == "radix",
                  let literal = base.expression.as(IntegerLiteralExprSyntax.self)?.literal.text,
                  let radix = Int(literal.replacingOccurrences(of: "_", with: "")), [2, 8, 16].contains(radix),
                  let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                      node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
                  node.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return }
            candidates.append(Candidate(call: node, name: name, text: text, radix: radix))
        }
    }
}

private extension SourceKittenDictionary {
    var isStandardRadixInitializer: Bool {
        let standard = "s:s17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufc"
        guard moduleName == "Swift", value["key.is_system"]?.isEqualTo(true) == true,
              let symbolIdentifier else { return false }
        return symbolIdentifier == standard || symbolIdentifier.hasPrefix(standard + "::SYNTHESIZED::")
    }
}
