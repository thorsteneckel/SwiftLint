import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ExpandingProcessWildcardRule: AnalyzerRule {
    var configuration = ExpandingProcessWildcardConfiguration()

    static let description = RuleDescription(
        identifier: "expanding_process_wildcard",
        name: "Expanding Process Wildcard",
        description: "Review filename wildcards passed to a consumer that expands them",
        rationale: """
            Foundation passes each element of `Process.arguments` as a separate argument. A filename
            wildcard can select multiple names when an explicitly invoked shell expands an unquoted
            operand, or when the receiving tool documents its own glob option. Use `glob_options` to
            register those tool options by absolute executable path and option name.

            For a shell, the analyzer checks a simple command with unquoted `*` or `?` operands.
            Quoted or escaped wildcards and independent argv elements passed to ordinary commands
            are preserved. When the intended file set matters, enumerate and validate it explicitly.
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
        guard let calls = FoundationProcessCalls(file: file, arguments: compilerArguments) else { return [] }
        return calls.launches.flatMap { launch -> [StyleViolation] in
            guard let tool = calls.executablePath(launch), let args = calls.argumentList(launch) else { return [] }
            let matches: [ExprSyntax]
            if ["/bin/sh", "/bin/bash", "/bin/zsh"].contains(tool), args.count >= 2, calls.string(args[0]) == "-c",
               let script = calls.string(args[1]), Self.hasShellGlob(script) {
                matches = [args[1]]
            } else {
                let options = Set(configuration.globOptions.filter { $0.executable == tool }.map(\.option))
                matches = Self.optionGlobs(args, options: options, calls: calls)
            }
            return matches.map {
                let location = Location(file: file, position: $0.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private static func optionGlobs(
        _ args: [ExprSyntax], options: Set<String>, calls: FoundationProcessCalls
    ) -> [ExprSyntax] {
        guard !options.isEmpty else { return [] }
        var matches = [ExprSyntax]()
        var previousOption = false
        for arg in args {
            let text = calls.string(arg)
            if previousOption {
                if let literal = calls.value(arg)?.as(StringLiteralExprSyntax.self), containsPattern(literal) {
                    matches.append(arg)
                }
                previousOption = false
            } else if text == "--" {
                break
            } else {
                guard let text else { break }
                previousOption = options.contains(text)
            }
        }
        return matches
    }

    private static func containsPattern(_ literal: StringLiteralExprSyntax) -> Bool {
        if let text = literal.representedLiteralValue {
            return unescapedWildcard(text)
        }
        return literal.segments.contains { segment in
            guard segment.is(StringSegmentSyntax.self),
                  let text = literal.with(\.segments, [segment]).representedLiteralValue,
                  let slash = text.lastIndex(of: Character("/")) else { return false }
            return unescapedWildcard(String(text[text.index(after: slash)...]))
        }
    }

    private static func unescapedWildcard(_ word: String) -> Bool {
        var escaped = false
        var inBrackets = false
        for char in word {
            if escaped {
                escaped = false
            } else if char == "\\" {
                escaped = true
            } else if char == "[" {
                inBrackets = true
            } else if char == "]" {
                inBrackets = false
            } else if !inBrackets, "*?".contains(char) {
                return true
            }
        }
        return false
    }

    private static func hasShellGlob(_ command: String) -> Bool {
        var quote: Character?
        var escaped = false
        var words = [String]()
        var word = ""
        var wildcard = false
        var active = false
        for char in command {
            if escaped {
                word.append(char)
                active = true
                escaped = false
            } else if char == "\\", quote != "'" {
                escaped = true
            } else if char == quote {
                quote = nil
            } else if quote == nil, char == "\"" || char == "'" {
                quote = char
                active = true
            } else if quote == nil, char == " " || char == "\t" {
                if active {
                    words.append(word)
                }
                word = ""
                active = false
            } else {
                guard !"\n\r".contains(char), !(quote == nil && ";&|<>()#{}[]".contains(char)),
                      !(quote != "'" && "$`".contains(char)) else { return false }
                if quote == nil, !words.isEmpty, "*?".contains(char) {
                    wildcard = true
                }
                word.append(char)
                active = true
            }
        }
        if active {
            words.append(word)
        }
        return !escaped && quote == nil && wildcard && isSimpleCommand(words.first)
    }

    private static func isSimpleCommand(_ word: String?) -> Bool {
        guard let word, !word.isEmpty,
              word.allSatisfy({ $0.isLetter || $0.isNumber || "/_.-".contains($0) }) else { return false }
        let reserved = ["set", "unset", "export", "alias", "eval", "case", "if", "for", "while", "function", "noglob"]
        return !reserved.contains(word)
    }
}
