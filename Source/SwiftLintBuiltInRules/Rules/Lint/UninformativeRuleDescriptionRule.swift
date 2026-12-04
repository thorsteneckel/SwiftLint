import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct UninformativeRuleDescriptionRule: AnalyzerRule {
    var configuration = UninformativeRuleDescriptionConfiguration()

    static let description = RuleDescription(
        identifier: "uninformative_rule_description",
        name: "Uninformative Rule Description",
        description: "Give rule summaries a concise description of the condition they detect",
        rationale: """
            Rule summaries appear in the documentation and can become the diagnostic itself. Give readers
            enough information to recognize the issue. Put longer explanations and examples in the rationale.
            The rule checks literal summaries passed to SwiftLintCore.RuleDescription. It accepts short
            instructions and explanations in any language. It also accepts computed or localized summaries.
            Set `maximum_summary_words` to a positive number to limit whitespace-separated words. A value
            of zero leaves the length unrestricted.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.maximumSummaryWords = configuration.maximumSummaryWords
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            guard let symbol = ResolvedSymbolPath(at: candidate.label, in: path, compilerArguments: compilerArguments),
                  symbol.components.count == 3, symbol.components[0] == "SwiftLintCore",
                  symbol.components[1] == "RuleDescription",
                  symbol.components[2].hasPrefix("init(identifier:name:description:") else { return nil }
            let location = Location(file: file, position: candidate.value.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: candidate.reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var maximumSummaryWords = 0
        var candidates = [(label: TokenSyntax, value: ExprSyntax, reason: String)]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let summary = node.arguments.first(where: { $0.label?.text == "description" }),
                  let label = summary.label,
                  let text = literal(summary.expression),
                  let name = node.arguments.first(where: { $0.label?.text == "name" }),
                  let identifier = node.arguments.first(where: { $0.label?.text == "identifier" })
            else { return }
            let words = words(in: text)
            let titles = [name, identifier].compactMap { literal($0.expression) }.map(self.words(in:))
            if words.isEmpty || titles.contains(words) || [["todo"], ["fixme"], ["tbd"]].contains(words) {
                candidates.append((label, summary.expression, "Describe what this rule detects"))
            } else if maximumSummaryWords > 0, text.split(whereSeparator: \.isWhitespace).count > maximumSummaryWords {
                let reason = "Limit the summary to \(maximumSummaryWords) words and move the explanation to rationale"
                candidates.append((label, summary.expression, reason))
            }
        }

        private func literal(_ expression: ExprSyntax) -> String? {
            expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }

        private func words(in text: String) -> [String] {
            text.lowercased().split { $0.isWhitespace || $0.isPunctuation }.map(String.init)
        }
    }
}
