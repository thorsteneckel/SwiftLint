import Foundation
import SwiftLintCore
import SwiftSyntax

struct SuspiciousCharacterSetTrimRule: AnalyzerRule {
    var configuration = SuspiciousCharacterSetTrimConfiguration()

    static let description = RuleDescription(
        identifier: "suspicious_character_set_trim",
        name: "Suspicious Character Set Trim",
        description: "Check whether trimming a word-like character set was intended to remove an exact affix",
        rationale: """
            Foundation trims individual members of the set from both ends. For example, trimming
            `"json.json"` with `CharacterSet(charactersIn: ".json")` removes every character.
            Removing the exact suffix ".json" would leave "json".

            Review dotted affixes and word-like strings of letters. Lists of digits, punctuation, and ordered
            alphabets remain available. Add intentional spellings to `allowed_character_sets`. The intended
            side and exact sequence depend on the caller, so the rule offers no automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet name = \"A.B\".trimmingCharacters(in: CharacterSet(charactersIn: \".,\"))",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet _ = \"json.json\".trimmingCharacters(in: ↓CharacterSet(charactersIn: \".json\"))",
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
        return visitor.calls.compactMap { token, item in
            var visited = Set<Int>()
            guard let value = visitor.constants.value(
                of: item, in: path, arguments: compilerArguments, visited: &visited
            ),
                  let call = value.as(FunctionCallExprSyntax.self),
                  let literal = FoundationCharacterSetLiteral(
                    call, path: path, arguments: compilerArguments, constants: visitor.constants
                  ), !configuration.allowedCharacterSets.contains(literal.characters),
                  looksLikeAffix(literal.characters),
                  let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments,
                                                  requiringSystem: true),
                  symbol.components.count == 3, ["Foundation", "FoundationEssentials"].contains(symbol.components[0]),
                  ["StringProtocol", "NSString", "String"].contains(symbol.components[1]),
                  symbol.components[2] == "trimmingCharacters(in:)" else { return nil }
            let location = Location(file: file, position: item.positionAfterSkippingLeadingTrivia)
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity, location: location
            )
        }
    }

    private func looksLikeAffix(_ value: String) -> Bool {
        if value.wholeMatch(of: #/(?:\.[\p{L}\p{N}]{2,}|\p{L}{2,}\.)/#) != nil {
            return true
        }
        let scalars = value.unicodeScalars
        guard scalars.count >= 4, scalars.allSatisfy(\.properties.isAlphabetic) else { return false }
        let adjacent = zip(scalars, scalars.dropFirst())
        return adjacent.contains(where: <) && adjacent.contains(where: >)
    }
}

private extension SuspiciousCharacterSetTrimRule {
    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [(TokenSyntax, ExprSyntax)]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "trimmingCharacters", let item = node.arguments.onlyElement,
                  item.label?.text == "in" else { return }
            calls.append((member.declName.baseName, item.expression))
        }
    }
}
