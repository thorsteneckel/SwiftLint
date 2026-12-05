import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RedundantRegexEscapeRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_regex_escape",
        name: "Redundant Regex Escape",
        description: "Use the literal spelling of punctuation with the same meaning in this Swift regex",
        rationale: """
            In a native regex literal, a comma matches itself both inside and outside a character class.
            A period matches itself inside a simple class, but outside a class it can match other characters.
            This advisory compares the literal atoms, class boundaries and operators before and after removing
            the escapes and checks both spellings with Swift's regex engine. It covers ASCII text, simple classes,
            anchors and common quantifiers. Escaped controls, delimiters, ranges, class set operations, groups,
            extended modes and interpolated patterns keep their existing spelling.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let regex = #/one\\.two/#",
            "let regex = #/[a\\-z]/#",
            "let regex = #/a\\nb/#",
            "let regex = #/a\\\\,b/#",
            "let pattern = #\"a\\,b\"#",
        ]),
        triggeringExamples: #examples([
            "let regex = #/one↓\\,two/#",
            "let regex = /[a↓\\.z]/",
            "let regex = ##/^[a↓\\|z]+↓\\!$/##",
        ])
    )
}

private extension RedundantRegexEscapeRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: RegexLiteralExprSyntax) {
            guard !node.hasError, node.openingPounds?.text == node.closingPounds?.text,
                  case let .regexLiteralPattern(pattern) = node.regex.tokenKind, pattern.utf8.contains(0x5C),
                  let original = Pattern(pattern), !original.escapes.isEmpty else { return }
            let kept = pattern.utf8.enumerated().compactMap { original.escapes.contains($0.offset) ? nil : $0.element }
            guard let candidate = String(bytes: kept, encoding: .utf8), Pattern(candidate)?.atoms == original.atoms,
                  (try? Regex<AnyRegexOutput>(pattern)) != nil,
                  (try? Regex<AnyRegexOutput>(candidate)) != nil else { return }
            let start = node.regex.positionAfterSkippingLeadingTrivia
            violations.append(contentsOf: original.escapes.sorted().map { start.advanced(by: $0) })
        }
    }

    enum Atom: Equatable {
        case literal(UInt8)
        case syntax(UInt8)
    }

    struct Pattern {
        var atoms = [Atom]()
        var escapes = Set<Int>()

        init?(_ pattern: String) {
            let bytes = Array(pattern.utf8)
            var insideClass = false
            var index = 0
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "\\") {
                    index += 1
                    guard index < bytes.count else { return nil }
                    let next = bytes[index]
                    if Self.isPlainPunctuation(next, insideClass: insideClass) {
                        escapes.insert(index - 1)
                    } else if !#"\[]^$.*+?|()/{}-"#.utf8.contains(next) {
                        return nil
                    }
                    atoms.append(.literal(next))
                } else if byte == UInt8(ascii: "["), !insideClass {
                    insideClass = true
                    atoms.append(.syntax(byte))
                } else if byte == UInt8(ascii: "]"), insideClass {
                    insideClass = false
                    atoms.append(.syntax(byte))
                } else if byte.isASCIILetterOrDigit || Self.isPlainPunctuation(byte, insideClass: insideClass) {
                    atoms.append(.literal(byte))
                } else if insideClass ? byte == UInt8(ascii: "^") : "^$.*+?|".utf8.contains(byte) {
                    atoms.append(.syntax(byte))
                } else {
                    return nil
                }
                index += 1
            }
            if insideClass {
                return nil
            }
        }

        private static func isPlainPunctuation(_ byte: UInt8, insideClass: Bool) -> Bool {
            if #"!%,:;@_='<>""#.utf8.contains(byte) {
                return true
            }
            return insideClass ? ".$|?*+(){}".utf8.contains(byte) : byte == UInt8(ascii: "-")
        }
    }
}

private extension UInt8 {
    var isASCIILetterOrDigit: Bool {
        (48...57).contains(self) || (65...90).contains(self) || (97...122).contains(self)
    }
}
