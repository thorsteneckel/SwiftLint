import SwiftLintCore
@_spi(Diagnostics)
import SwiftParser
@_spi(RawSyntax)
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PossibleRawStringInterpolationRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "possible_raw_string_interpolation",
        name: "Possible Raw String Interpolation",
        description: "Review interpolation-like text without delimiter hashes in an extended string",
        rationale: """
            Extended string literals require delimiter-matching hashes in an interpolation introducer.
            This optional advisory reports a literal text segment containing a single backslash followed by a
            parenthesized ASCII identifier without any hashes. Such text can be intentional, for example in
            templates, regular expressions or source-code examples. The rule cannot infer intent or whether a
            matching variable exists and provides no automatic correction. It skips malformed literals, escaped
            or adjacent backslash sequences, other hash mismatches, Unicode and escaped identifiers, whitespace,
            and compound expressions. Comments, regex literals and ordinary strings are not checked.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            ##"let value = #"Hello \#(name)"#"##,
            ###"let value = ##"Hello \##(name)"##"###,
            ##"let value = #"Hello \\(name)"#"##,
            ##"let value = #"\#\(name)"#"##,
            ###"let value = ##"\##\(name)"##"###,
            ##"let value = #"Hello \(name.first)"#"##,
            ##"let value = #"Hello \( name )"#"##,
            ##"let value = #"Hello \(café)"#"##,
            ##"let value = #"Hello \(`name`)"#"##,
            ##"let value = #"Hello \(true)"#"##,
            ###"let value = ##"Hello \#(name)"##"###,
            #"let value = "Hello \\(name)""#,
            ##"// #"Hello \(name)"#"##,
            ##"let value = #"Hello \(name)""##.asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            ##"let value = #"Hello ↓\(name)"#"##.asExample(testWrappingInString: false),
            ###"let value = ##"Hello ↓\(name)"##"###.asExample(testWrappingInString: false),
            ##"let value = #"↓\(first) and ↓\(_second2)"#"##.asExample(testWrappingInString: false),
            ##"let value = #"😀 ↓\(name)"#"##.asExample(testWrappingInString: false),
            ##"let value = #"\#(actual) then ↓\(name)"#"##.asExample(testWrappingInString: false),
            ##"let value = #"Issue #↓\(number)"#"##.asExample(testWrappingInString: false),
            ###"let value = ##"#↓\(number)"##"###.asExample(testWrappingInString: false),
            ##"let value = #"\#\#↓\(number)"#"##.asExample(testWrappingInString: false),
            ###"let value = ##"\##\##↓\(number)"##"###.asExample(testWrappingInString: false),
        ])
    )
}

private extension PossibleRawStringInterpolationRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: StringLiteralExprSyntax) {
            guard !node.hasError, let opening = node.openingPounds, let closing = node.closingPounds,
                  opening.presence == .present, closing.presence == .present,
                  opening.text == closing.text, !opening.text.isEmpty else { return }
            for segment in node.segments {
                guard let text = segment.as(StringSegmentSyntax.self), text.content.presence == .present else {
                    continue
                }
                let bytes = Array(text.content.text.utf8)
                let hashCount = opening.text.utf8.count
                var escapedThrough = -1
                for index in bytes.indices where bytes[index] == 92 {
                    guard index > escapedThrough else { continue }
                    if hasEscapedBackslash(in: bytes, at: index, hashCount: hashCount) {
                        escapedThrough = index + hashCount + 1
                        continue
                    }
                    guard index == 0 || bytes[index - 1] != 92,
                          index + 3 < bytes.count, bytes[index + 1] == 40 else { continue }
                    let nameStart = index + 2
                    guard isIdentifierStart(bytes[nameStart]) else { continue }
                    var end = nameStart + 1
                    while end < bytes.count, isIdentifierContinuation(bytes[end]) {
                        end += 1
                    }
                    guard end < bytes.count, bytes[end] == 41,
                          isPlainIdentifier(Array(bytes[nameStart..<end])) else { continue }
                    violations.append(text.content.positionAfterSkippingLeadingTrivia.advanced(by: index))
                }
            }
        }

        private func hasEscapedBackslash(in bytes: [UInt8], at index: Int, hashCount: Int) -> Bool {
            let end = index + hashCount + 1
            guard end < bytes.count, bytes[end] == 92 else { return false }
            return bytes[(index + 1)..<end].allSatisfy { $0 == 35 }
        }

        private func isIdentifierStart(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || byte == 95
        }

        private func isIdentifierContinuation(_ byte: UInt8) -> Bool {
            isIdentifierStart(byte) || (48...57).contains(byte)
        }

        private func isPlainIdentifier(_ bytes: [UInt8]) -> Bool {
            guard bytes != [95] else { return false }
            return bytes.withUnsafeBufferPointer { buffer in
                guard let keyword = Keyword(SyntaxText(baseAddress: buffer.baseAddress, count: buffer.count)) else {
                    return true
                }
                return !TokenKind.keyword(keyword).isLexerClassifiedKeyword
            }
        }
    }
}
