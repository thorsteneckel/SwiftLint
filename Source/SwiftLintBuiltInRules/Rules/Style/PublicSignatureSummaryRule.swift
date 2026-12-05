import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PublicSignatureSummaryRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "public_signature_summary",
        name: "Public Signature Summary",
        description: "Explain the contract of a public function when its summary just repeats the displayed signature",
        rationale: """
            A caller already sees the signature and its argument labels on the symbol page. Use the summary to
            explain the operation, effect or returned value. The analyzer compares the compiler-rendered abstract
            with the symbol's path component, declaration fragments and written Swift signature. A single inline
            code span or a final sentence period can surround the repeated signature. Examples in the discussion,
            identifiers in sentences, inherited documentation and inaccessible declarations are left alone.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Computes the total for a group.\npublic func total(_ n: Int) -> Int { n }",
            "/// Call `total(_:)` to count items.\npublic func total(_ n: Int) -> Int { n }",
        ]),
        triggeringExamples: #examples([
            "/// func total(_ n: Int) -> Int\npublic func ↓total(_ n: Int) -> Int { n }",
            "/// `total(_:)`.\npublic func ↓total(_ n: Int) -> Int { n }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visibility = PublicDocCVisibility(path: path, arguments: compilerArguments)
        return CompiledDocComment.attached(in: file).compactMap { doc -> StyleViolation? in
            guard let function = doc.name.parent?.as(FunctionDeclSyntax.self), !function.hasError,
                  let markup = doc.markup(in: path, arguments: compilerArguments),
                  let summary = Self.summary(in: markup), visibility.isPublicDeclaration(doc.name),
                  let symbol = ResolvedSymbolPath(at: doc.name, in: path, compilerArguments: compilerArguments),
                  symbol.isIndependentDeclarationAtToken, let displayed = symbol.declarationText,
                  let title = symbol.components.last else { return nil }
            let written = function.funcKeyword.trimmedDescription + " " + function.name.trimmedDescription +
                (function.genericParameterClause?.description ?? "") + function.signature.description +
                (function.genericWhereClause?.description ?? "")
            let basic = "func \(function.name.text)()"
            if function.modifiers.isEmpty,
               doc.comments.onlyElement?.text.utf8.elementsEqual(("/// " + basic).utf8) == true,
               written.trimmingCharacters(in: .whitespacesAndNewlines).utf8.elementsEqual(basic.utf8) {
                return nil
            }
            guard summary.utf8.elementsEqual(title.utf8) || Self.equivalent(summary, to: displayed) ||
                    Self.equivalent(summary, to: written) else { return nil }
            let location = Location(file: file, position: doc.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static func summary(in markup: String) -> String? {
        let start = "<Abstract><Para>"
        guard markup.hasPrefix(start), let stop = markup.range(of: "</Para></Abstract>") else { return nil }
        var body = String(markup[markup.index(markup.startIndex, offsetBy: start.count)..<stop.lowerBound])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if body.last == "." {
            body.removeLast()
        }
        if body.hasPrefix("<codeVoice>"), body.hasSuffix("</codeVoice>") {
            body = String(body.dropFirst("<codeVoice>".count).dropLast("</codeVoice>".count))
        }
        guard !body.contains("<") else { return nil }
        return body.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func equivalent(_ summary: String, to declaration: String) -> Bool {
        guard summary.hasPrefix("func ") || summary.contains(" func ") else { return false }
        let written = Parser.parse(source: declaration)
        let documented = Parser.parse(source: summary)
        guard !written.hasError, !documented.hasError else { return false }
        let tokens = documented.tokens(viewMode: .sourceAccurate)
        guard !tokens.contains(where: {
            ($0.leadingTrivia + $0.trailingTrivia).contains { piece in
                switch piece {
                case .lineComment, .blockComment, .docBlockComment, .docLineComment: true
                default: false
                }
            }
        }) else { return false }
        return tokens.elementsEqual(written.tokens(viewMode: .sourceAccurate)) {
            $0.text.utf8.elementsEqual($1.text.utf8)
        }
    }
}
