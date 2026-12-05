import Foundation
import SwiftLintCore
import SwiftSyntax

struct InvalidStoredRegexBracketRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invalid_stored_regex_bracket",
        name: "Invalid Stored Regex Bracket",
        description: "Check a closing bracket in a stored pattern rejected by its regex engine",
        rationale: """
            A closing square bracket can be a literal or part of a character class. The result depends
            on the regex dialect and on the Swift string's decoded contents. Follow immutable, same-file
            pattern bindings into a Swift Regex or Foundation initializer and check its actual engine.

            Report a rejected pattern only when escaping a single unescaped closing bracket in exactly
            one place makes it compile. Patterns with more than 32 candidate brackets are skipped.
            The diagnostic gives the zero-based UTF-8 byte offset within
            the evaluated pattern. Direct initializer literals are covered by `invalid_regex_pattern`.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            #"import Foundation; let p = "x]"; let result = try NSRegularExpression(pattern: p)"#.asExample(),
        ],
        triggeringExamples: [
            #"let pattern = "[]]"; let result = try Regex(↓pattern)"#.asExample(),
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
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        return visitor.calls.compactMap { call in
            guard let first = call.arguments.first else { return nil }
            var visited = Set<Int>()
            guard let value = visitor.constants.value(
                of: first.expression, in: path, arguments: compilerArguments, visited: &visited
            ),
                  let literal = value.as(StringLiteralExprSyntax.self) else { return nil }
            var copy = call
            copy.arguments[copy.arguments.startIndex].expression = ExprSyntax(literal)
            guard let pattern = StaticRegexPattern(copy, allowedOptions: StaticRegexPattern.allICUOptions),
                  pattern.text.contains("]"), pattern.text.contains("["),
                  Self.isStandard(call, dialect: pattern.dialect, path: path, arguments: compilerArguments),
                  !pattern.isValid, let offset = Self.uniqueEscape(in: pattern) else { return nil }
            let reason = "The regex rejects this pattern. Escaping `]` at UTF-8 byte \(offset) makes it compile"
            let location = Location(file: file, position: first.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }

    private static func isStandard(
        _ call: FunctionCallExprSyntax, dialect: StaticRegexPattern.Dialect, path: URL, arguments: [String]
    ) -> Bool {
        switch dialect {
        case .icu:
            guard let label = call.arguments.first?.label else { return false }
            let symbol = ResolvedSymbolPath(at: label, in: path, compilerArguments: arguments, requiringSystem: true)
            return symbol?.components == ["Foundation", "NSRegularExpression", "init(pattern:options:)"]
        case .swift:
            let callee = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ??
                call.calledExpression
            guard let name = callee.as(DeclReferenceExprSyntax.self)?.baseName ??
                callee.as(MemberAccessExprSyntax.self)?.declName.baseName else { return false }
            return StandardRegexConstruction.usesStandardInitializer(at: name, in: path, arguments: arguments)
        }
    }

    private static func uniqueEscape(in pattern: StaticRegexPattern) -> Int? {
        let bytes = Array(pattern.text.utf8)
        guard let sites = unescapedBrackets(in: bytes) else { return nil }
        var found: Int?
        for site in sites {
            var edited = bytes
            edited.insert(92, at: site)
            guard let revised = String(bytes: edited, encoding: .utf8) else { return nil }
            let valid = switch pattern.dialect {
            case .icu: pattern.foundationRegex(for: revised) != nil
            case .swift: (try? Regex<AnyRegexOutput>(revised)) != nil
            }
            if valid {
                guard found == nil else { return nil }
                found = site
            }
        }
        return found
    }

    private static func unescapedBrackets(in bytes: [UInt8]) -> [Int]? {
        var escaped = false
        var sites = [Int]()
        for (index, byte) in bytes.enumerated() {
            if escaped {
                escaped = false
            } else if byte == 92 {
                escaped = true
            } else if byte == 93 {
                sites.append(index)
                // Bound the number of compiler invocations on a malformed pattern.
                if sites.count > 32 {
                    return nil
                }
            }
        }
        return sites
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [FunctionCallExprSyntax]()
        var constants = FileLocalConstants()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let argument = node.arguments.first, argument.expression.is(DeclReferenceExprSyntax.self),
                  [nil, "pattern"].contains(argument.label?.text) else { return }
            let spelling = node.calledExpression.trimmedDescription
            if spelling.hasPrefix("Regex") || spelling.hasPrefix("NSRegularExpression") ||
                spelling.hasPrefix("Foundation.NSRegularExpression") {
                calls.append(node)
            }
        }
    }
}
