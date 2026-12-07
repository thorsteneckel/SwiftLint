import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ExplicitParsingRadixRule: AnalyzerRule {
    var configuration = ExplicitParsingRadixConfiguration()

    static let description = RuleDescription(
        identifier: "explicit_parsing_radix",
        name: "Explicit Parsing Radix",
        description: "Review integer parsing that conflicts with a configured parameter's radix contract",
        kind: .lint,
        nonTriggeringExamples: #examples(["let number = Int(text)"]),
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path?.filepath, !compilerArguments.isEmpty else { return [] }
        let visitor = ParsingRadixVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            func cursor(_ offset: AbsolutePosition) -> [String: any SourceKitRepresentable]? {
                try? Request.cursorInfoWithoutSymbolGraph(
                    file: path, offset: ByteCount(offset), arguments: compilerArguments
                ).sendIfNotDisabled()
            }
            guard let argumentInfo = cursor(candidate.argument),
                  let kind = argumentInfo["key.kind"] as? String,
                  kind == "source.lang.swift.ref.var.local",
                  let declarationOffset = argumentInfo["key.offset"] as? Int64,
                  let declarationFile = argumentInfo["key.filepath"] as? String,
                  URL(fileURLWithPath: declarationFile).resolvingSymlinksInPath() ==
                    URL(fileURLWithPath: path).resolvingSymlinksInPath(),
                  let declaration = cursor(AbsolutePosition(utf8Offset: Int(declarationOffset))),
                  let declarationKind = declaration["key.kind"] as? String,
                  declarationKind == "source.lang.swift.decl.var.parameter",
                  let usr = argumentInfo["key.usr"] as? String,
                  let expected = configuration.radix(for: usr),
                  candidate.radix != expected,
                  let declarationUSR = declaration["key.usr"] as? String, declarationUSR == usr,
                  let initializer = cursor(candidate.initializer),
                  let typeUSR = initializer["key.usr"] as? String, typeUSR == "s:Si",
                  Self.isStandardInitializer(initializer, explicitRadix: candidate.explicitRadix) else { return nil }
            return StyleViolation(ruleDescription: Self.description,
                                  severity: configuration.severityConfiguration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(candidate.initializer)))
        }
    }

    static func isStandardInitializer(_ response: [String: any SourceKitRepresentable], explicitRadix: Bool) -> Bool {
        let generic = "s:s17FixedWidthIntegerPsE_5radixxSgqd___SitcSyRd__lufc"
        let expected = explicitRadix ? [generic] : [generic, "s:s17FixedWidthIntegerPsEyxSgSScfc"]
        return SourceKittenDictionary(response).secondarySymbols.contains { symbol in
            guard let usr = symbol.value["key.usr"] as? String,
                  let system = symbol.value["key.is_system"] else { return false }
            return expected.contains(usr) && system.isEqualTo(true)
        }
    }
}

final class ParsingRadixVisitor: SyntaxVisitor {
    struct Candidate {
        let initializer: AbsolutePosition
        let argument: AbsolutePosition
        let radix: Int
        let explicitRadix: Bool
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard node.trailingClosure == nil, node.additionalTrailingClosures.isEmpty,
              let initializer = initializerToken(node.calledExpression), (1...2).contains(node.arguments.count),
              let first = node.arguments.first, first.label == nil,
              let input = first.expression.as(DeclReferenceExprSyntax.self) else { return }
        let radix: Int
        if node.arguments.count == 1 {
            radix = 10
        } else {
            guard let second = node.arguments.last, second.label?.text == "radix",
                  let literal = second.expression.as(IntegerLiteralExprSyntax.self),
                  let value = integerValue(literal.literal.text),
                  (2...36).contains(value) else { return }
            radix = value
        }
        candidates.append(Candidate(initializer: initializer.positionAfterSkippingLeadingTrivia,
                                    argument: input.baseName.positionAfterSkippingLeadingTrivia, radix: radix,
                                    explicitRadix: node.arguments.count == 2))
    }

    private func initializerToken(_ expression: ExprSyntax) -> TokenSyntax? {
        if let reference = expression.as(DeclReferenceExprSyntax.self), reference.baseName.text == "Int" {
            return reference.baseName
        }
        if let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "Int",
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
            return member.declName.baseName
        }
        return nil
    }

    private func integerValue(_ text: String) -> Int? {
        let digits = text.replacingOccurrences(of: "_", with: "")
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where digits.hasPrefix(prefix) {
            return Int(digits.dropFirst(2), radix: radix)
        }
        return Int(digits)
    }
}
