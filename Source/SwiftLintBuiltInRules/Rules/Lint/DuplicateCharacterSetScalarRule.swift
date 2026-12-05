import Foundation
import SwiftLintCore
import SwiftSyntax

struct DuplicateCharacterSetScalarRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_character_set_scalar",
        name: "Duplicate Character Set Scalar",
        description: "List each Unicode scalar once in a character set literal",
        rationale: """
            Foundation's CharacterSet stores membership by Unicode scalar. A repeated scalar in the
            `charactersIn:` argument has no additional effect. The rule compares the decoded scalar values,
            so a literal escape can repeat a visible character. Canonically equivalent strings can have
            different scalar sequences and are checked as written.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet separators = CharacterSet(charactersIn: \",.;:\")",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet separators = CharacterSet(charactersIn: ↓\",.;,\")",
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
        return visitor.calls.compactMap { call in
            guard let literal = FoundationCharacterSetLiteral(
                call, path: path, arguments: compilerArguments, constants: visitor.constants
            ) else { return nil }
            var seen = Set<Unicode.Scalar>()
            guard literal.characters.unicodeScalars.contains(where: { !seen.insert($0).inserted }) else { return nil }
            let location = Location(file: file, position: literal.argument.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }
}

private extension DuplicateCharacterSetScalarRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if node.arguments.onlyElement?.label?.text == "charactersIn" {
                calls.append(node)
            }
        }
    }
}
