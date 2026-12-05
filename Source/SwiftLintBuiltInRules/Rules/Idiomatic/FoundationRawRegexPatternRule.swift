import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FoundationRawRegexPatternRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "foundation_raw_regex_pattern",
        name: "Foundation Raw Regex Pattern",
        description: "Use extended string delimiters to make a Foundation regex's backslashes readable",
        rationale: """
            In `NSRegularExpression` a backslash belongs to the ICU pattern after Swift has evaluated the
            string. Extended string delimiters can remove a second layer of escapes from that pattern.
            The rule checks that the proposed literal is no longer than the original, evaluates to identical
            UTF-8 bytes and selects the same Foundation initializer with the same options.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: [
            ##"import Foundation; let expression = try NSRegularExpression(pattern: #"\d+\s+"#)"##.asExample(),
        ],
        triggeringExamples: [
            #"import Foundation; let expression = try NSRegularExpression(pattern: ↓"\\d+\\s+")"#.asExample(),
        ],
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
        return visitor.patterns.compactMap { candidate in
            guard candidate.verifies(in: file, path: path, arguments: compilerArguments) else { return nil }
            let reason = "Use extended string delimiters for this ICU pattern: " + candidate.replacement
            let location = Location(file: file, position: candidate.literal.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private struct Candidate {
        let literal: StringLiteralExprSyntax
        let label: TokenSyntax
        let replacement: String

        init?(_ call: FunctionCallExprSyntax) {
            let allowed = StaticRegexPattern.allICUOptions.subtracting(.ignoreMetacharacters)
            guard let argument = call.arguments.first, let label = argument.label,
                  let literal = argument.expression.as(StringLiteralExprSyntax.self),
                  literal.openingPounds == nil, literal.openingQuote.tokenKind == .stringQuote,
                  let segment = literal.segments.onlyElement?.as(StringSegmentSyntax.self),
                  segment.content.text.contains("\\\\"),
                  let pattern = StaticRegexPattern(call, allowedOptions: allowed),
                  pattern.dialect == .icu, pattern.isValid,
                  pattern.text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
                  !pattern.text.contains(where: \.isNewline) else { return nil }
            let pounds = Self.delimiter(for: pattern.text)
            let replacement = pounds + "\"" + pattern.text + "\"" + pounds
            guard replacement.utf8.count <= literal.trimmedDescription.utf8.count,
                  let item = Parser.parse(source: replacement).statements.onlyElement?.item,
                  let parsed = item.as(StringLiteralExprSyntax.self),
                  !parsed.hasError, parsed.representedLiteralValue?.utf8.elementsEqual(pattern.text.utf8) == true
            else { return nil }
            self.literal = literal
            self.label = label
            self.replacement = replacement
        }

        private static func delimiter(for pattern: String) -> String {
            var longest = 0
            var following: Int?
            for byte in pattern.utf8 {
                switch byte {
                case 34, 92: following = 0
                case 35:
                    if let count = following {
                        following = count + 1
                        longest = max(longest, count + 1)
                    }
                default: following = nil
                }
            }
            return String(repeating: "#", count: longest + 1)
        }

        func verifies(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let constructor = ["Foundation", "NSRegularExpression", "init(pattern:options:)"]
            guard let original = ResolvedSymbolPath(at: label, in: path, compilerArguments: arguments,
                                                    requiringSystem: true),
                  original.components == constructor else { return false }
            var bytes = Array(file.contents.utf8)
            let start = literal.positionAfterSkippingLeadingTrivia.utf8Offset
            bytes.replaceSubrange(start..<literal.endPositionBeforeTrailingTrivia.utf8Offset, with: replacement.utf8)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
                let selected = ResolvedSymbolPath(at: label, in: virtual, compilerArguments: inputs,
                                                  requiringSystem: true)
                return selected?.preciseIdentifier == original.preciseIdentifier
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var patterns = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = Candidate(node) {
                patterns.append(candidate)
            }
        }
    }
}
