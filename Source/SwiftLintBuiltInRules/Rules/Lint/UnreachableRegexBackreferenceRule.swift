import SwiftLintCore
import SwiftSyntax

struct UnreachableRegexBackreferenceRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unreachable_regex_backreference",
        name: "Unreachable Regex Backreference",
        description: "A backreference needs a capture that has completed on this matching path",
        rationale: """
            A reference before the target group closes, or in a mutually exclusive alternative, cannot
            use that capture. Enclosing repetitions can preserve a capture from a previous iteration.
            An optional group can participate and supply a valid capture.

            The rule checks engine-accepted Swift and Foundation patterns with literal text. It handles
            numbered and named groups, alternatives, classes, optional groups and simple repetitions.
            Patterns with dialect-specific group modifiers or ambiguous numeric escapes are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"let pattern = #/(a)?\1/#"#,
            #"let pattern = #/(?:(a)|(b)\1)+/#"#,
        ]),
        triggeringExamples: #examples([
            #"let pattern = ↓#/(a\1)/#"#,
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
        guard visitor.patterns.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.patterns.compactMap { pattern, call in
            if let call {
                switch pattern.dialect {
                case .swift:
                    guard let constructor = StandardRegexConstruction(call),
                          constructor.usesStandardInitializer(in: path, arguments: compilerArguments)
                    else { return nil }
                case .icu:
                    guard let token = call.arguments.first?.label,
                          let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments,
                                                          requiringSystem: true),
                          symbol.components == ["Foundation", "NSRegularExpression", "init(pattern:options:)"]
                    else { return nil }
                }
            }
            var flow = RegexBackreferenceFlow(pattern.text)
            let targets = Set(flow.unreachableCaptures()).sorted()
            guard targets.isNotEmpty, pattern.isValid else { return nil }
            let reason = "Capture cannot have completed at this backreference: " + targets.joined(separator: ", ")
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: pattern.position), reason: reason)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var patterns = [(StaticRegexPattern, FunctionCallExprSyntax?)]()

        override func visitPost(_ node: RegexLiteralExprSyntax) {
            if let pattern = StaticRegexPattern(node), pattern.text.contains("\\") {
                patterns.append((pattern, nil))
            }
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let pattern = StaticRegexPattern(node, allowedOptions: []), pattern.text.contains("\\") {
                patterns.append((pattern, node))
            }
        }
    }
}
