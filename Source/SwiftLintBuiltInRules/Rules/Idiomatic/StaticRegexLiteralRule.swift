import SwiftLintCore
import SwiftSyntax

struct StaticRegexLiteralRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "static_regex_literal",
        name: "Static Regex Literal",
        description: "Use a checked Swift regex literal for a fixed pattern that is stored or returned",
        rationale: """
            A regex literal is validated during compilation. The analyzer checks the proposed extended
            literal in the source file with its original compiler arguments and compares the complete
            output type. When the original initializer produces AnyRegexOutput, the suggestion explicitly
            erases the literal's output type to preserve indexed and named capture access.

            Dynamic patterns, optional error recovery, ICU initializers and incompatible capture types
            stay outside this check. Extended delimiters support source files with bare regex literals disabled.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func make(_ pattern: String) throws -> Regex<AnyRegexOutput> { return try Regex(pattern) }",
        ]),
        triggeringExamples: #examples([
            #"func make() throws -> Regex<Substring> { return try ↓Regex("abc", as: Substring.self) }"#,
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
        guard visitor.constructions.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.constructions.compactMap { candidate in
            guard let result = types[candidate.call],
                  let literal = candidate.literal(in: path, arguments: compilerArguments),
                  let replacement = candidate.verifiedReplacement(literal: literal, result: result, file: file,
                                                                  path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Write the fixed pattern as `\(replacement)`")
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constructions = [StandardRegexConstruction]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let construction = StandardRegexConstruction(node), construction.isStoredOrReturned {
                constructions.append(construction)
            }
        }
    }
}
