import Foundation
import SwiftLintCore
import SwiftSyntax

struct SplitRegexGraphemeClassRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "split_regex_grapheme_class",
        name: "Split Regex Grapheme Class",
        description: "Review a character class that matches individual scalars of a displayed character",
        rationale: """
            A decomposed accent, a flag or a joined emoji can look like one member of a character class.
            Foundation's ICU engine and Swift Regex in Unicode scalar mode can instead match its individual
            Unicode scalars. Swift's default grapheme matching can preserve the entire character.

            The rule verifies simple, positive literal classes in the selected engine. It checks Foundation
            construction and native matches with an explicit scalar mode, including immutable regex aliases.
            The diagnostic lists the participating code points. Choose the intended matching unit for each
            pattern before changing it.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func check() throws { _ = try #/[🇩🇪]/#.firstMatch(in: \"🇩🇪\") }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nfunc make() throws { _ = try NSRegularExpression(pattern: ↓\"[🇩🇪]\") }",
            "func check() throws { _ = try #/[🇩🇪]/#.matchingSemantics(.unicodeScalar).↓firstMatch(in: \"🇩🇪\") }",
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
        let context = Context(path: path, arguments: compilerArguments, constants: visitor.constants)
        return visitor.calls.compactMap { call in
            guard let use = context.patternUse(call),
                  let sequence = use.pattern.splitGrapheme(modes: use.modes) else { return nil }
            let engine = use.pattern.dialect == .swift ? "Swift Regex in Unicode scalar mode" : "Foundation ICU"
            let codes = sequence.unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
            let reason = "\(engine) matches one scalar of \(codes) at a time in this class"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: use.position), reason: reason)
        }
    }

    private struct PatternUse {
        let pattern: StaticRegexPattern
        let position: AbsolutePosition
        let modes: [RegexSemanticLevel]
    }

    private struct Context {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func patternUse(_ call: FunctionCallExprSyntax) -> PatternUse? {
            let options: NSRegularExpression.Options = [
                .caseInsensitive,
                .dotMatchesLineSeparators,
                .anchorsMatchLines,
                .useUnixLineSeparators,
            ]
            if let label = call.arguments.first?.label, label.text == "pattern",
               let pattern = StaticRegexPattern(call, allowedOptions: options), pattern.dialect == .icu,
               resolved(label) == ["Foundation", "NSRegularExpression", "init(pattern:options:)"],
               hasFoundationOptions(call) {
                return PatternUse(pattern: pattern, position: pattern.position, modes: [])
            }
            guard let method = call.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
            let name = method.declName.baseName
            let input: ExprSyntax?
            switch resolved(name) {
            case ["Swift", "Regex", name.text + "(in:)"]: input = method.base
            case ["Swift", "BidirectionalCollection", name.text + "(of:)"]:
                input = call.arguments.onlyElement?.expression
            default: return nil
            }
            guard let input else { return nil }
            return nativeUse(input, at: name.positionAfterSkippingLeadingTrivia)
        }

        private func nativeUse(_ input: ExprSyntax, at position: AbsolutePosition) -> PatternUse? {
            var modes = [RegexSemanticLevel]()
            var current = input
            var seen = Set<SyntaxIdentifier>()
            while let expression = value(of: current), seen.insert(expression.id).inserted {
                if let literal = expression.as(RegexLiteralExprSyntax.self),
                   let pattern = StaticRegexPattern(literal), modes.isNotEmpty {
                    return PatternUse(pattern: pattern, position: position, modes: modes.reversed())
                }
                guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
                if let constructor = StandardRegexConstruction(call), let pattern = StaticRegexPattern(call),
                   modes.isNotEmpty, constructor.usesStandardInitializer(in: path, arguments: arguments) {
                    return PatternUse(pattern: pattern, position: position, modes: modes.reversed())
                }
                guard let modifier = call.calledExpression.as(MemberAccessExprSyntax.self), let base = modifier.base,
                      resolved(modifier.declName.baseName) == ["Swift", "Regex", "matchingSemantics(_:)"],
                      let mode = call.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self)
                else { return nil }
                switch resolved(mode.declName.baseName) {
                case ["Swift", "RegexSemanticLevel", "unicodeScalar"]: modes.append(.unicodeScalar)
                case ["Swift", "RegexSemanticLevel", "graphemeCluster"]: modes.append(.graphemeCluster)
                default: return nil
                }
                current = base
            }
            return nil
        }

        private func hasFoundationOptions(_ call: FunctionCallExprSyntax) -> Bool {
            guard call.arguments.count > 1, let options = call.arguments.last?.expression else { return true }
            let expressions = options.as(ArrayExprSyntax.self)?.elements.map(\.expression) ?? [options]
            return expressions.allSatisfy {
                guard let token = $0.as(MemberAccessExprSyntax.self)?.declName.baseName else { return false }
                return resolved(token) == ["Foundation", "NSRegularExpression", "Options", token.text]
            }
        }

        private func value(of expression: ExprSyntax) -> ExprSyntax? {
            var current = expression
            var seen = Set<Int>()
            while let next = constants.value(of: current, in: path, arguments: arguments, visited: &seen) {
                if let attempt = next.as(TryExprSyntax.self) {
                    current = attempt.expression
                } else if let group = next.as(TupleExprSyntax.self), let element = group.elements.onlyElement {
                    current = element.expression
                } else {
                    return next
                }
            }
            return nil
        }

        private func resolved(_ token: TokenSyntax) -> [String]? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: arguments, requiringSystem: true)?.components
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let name = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName.text ?? ""
            if node.arguments.first?.label?.text == "pattern" ||
                ["firstMatch", "wholeMatch", "prefixMatch"].contains(name) {
                calls.append(node)
            }
        }
    }
}

private extension StaticRegexPattern {
    func splitGrapheme(modes: [RegexSemanticLevel]) -> Character? {
        guard let classes = simpleClasses, classes.contains(where: { $0.contains { $0.unicodeScalars.count > 1 } }),
              isValid else { return nil }
        for content in classes {
            let characterClass = "[" + content + "]"
            for character in content where character.unicodeScalars.count > 1 {
                if matchesScalars(of: character, in: characterClass, modes: modes) {
                    return character
                }
            }
        }
        return nil
    }

    private var simpleClasses: [String]? {
        guard !text.contains("\\"), !text.contains("(?"), !text.contains("#"), text.contains("[") else { return nil }
        var body: String?
        var classes = [String]()
        for scalar in text.unicodeScalars {
            if scalar == "[" {
                guard body == nil else { return nil }
                body = ""
            } else if scalar == "]" {
                guard let contents = body else { return nil }
                classes.append(contents)
                body = nil
            } else if body != nil {
                if scalar.isASCII, !scalar.properties.isAlphabetic, !(48...57).contains(scalar.value) {
                    return nil
                }
                body?.unicodeScalars.append(scalar)
            }
        }
        return body == nil ? classes : nil
    }

    private func matchesScalars(of character: Character, in pattern: String, modes: [RegexSemanticLevel]) -> Bool {
        let sample = String(character)
        let parts = character.unicodeScalars.map(String.init)
        switch dialect {
        case .icu:
            guard let regex = foundationRegex(for: pattern), let first = parts.first else { return false }
            func match(_ string: String) -> NSRange? {
                regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string))?.range
            }
            return match(sample) == NSRange(location: 0, length: first.utf16.count) &&
                parts.allSatisfy { match($0) == NSRange(location: 0, length: $0.utf16.count) }
        case .swift:
            guard let original = try? Regex<AnyRegexOutput>(pattern) else { return false }
            let regex = modes.reduce(original) { $0.matchingSemantics($1) }
            guard let match = try? regex.prefixMatch(in: sample), sample.unicodeScalars[match.range].count == 1
            else { return false }
            return parts.allSatisfy { (try? regex.wholeMatch(in: $0)) != nil }
        }
    }
}
