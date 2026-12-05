import Foundation
import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RedundantStringEscapeRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_string_escape",
        name: "Redundant String Escape",
        description: "Remove the redundant escape before this quote",
        rationale: """
            An apostrophe can be spelled directly in a Swift string. Extended delimiters and multiline strings can
            also admit unescaped double quotes. The rule reparses the suggested spelling as one literal and compares
            its decoded UTF-8 bytes. It preserves escapes for controls, backslashes, interpolation and delimiters.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let text = \"it's\"",
            "let text = \"quote: \\\" slash: \\\\ newline: \\n\"",
            "let text = \"\\\\'\"",
            "let text = #\"raw \\' and \\\" stay literal\"#",
            "let text = #\"delimiter: \\#\"#\"#",
            "let text = \"value: \\(name)\\'s\"",
            "let regex = #/['\\\"]+/#",
        ]),
        triggeringExamples: #examples([
            "let text = \"it↓\\'s\"",
            "let text = #\"it↓\\#'s\"#",
            "let text = ##\"one ↓\\##\" quote\"##",
            "let text = \"\"\"\n    one ↓\\\" quote\n    \"\"\"",
        ])
    )
}

private extension RedundantStringEscapeRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: StringLiteralExprSyntax) {
            guard !node.hasError else { return }
            let start = node.positionAfterSkippingLeadingTrivia
            let hashes = node.openingPounds?.text.utf8.count ?? 0
            let checkDouble = hashes > 0 || node.openingQuote.tokenKind == .multilineStringQuote
            let escapes = node.segments.flatMap { segment -> [Range<Int>] in
                guard let token = segment.as(StringSegmentSyntax.self)?.content else { return [] }
                let offset = token.positionAfterSkippingLeadingTrivia.utf8Offset - start.utf8Offset
                return token.quoteEscapes(offset: offset, hashes: hashes, checkDouble: checkDouble)
            }
            guard !escapes.isEmpty, let value = node.representedLiteralValue else { return }
            let source = Array(node.trimmedDescription.utf8)
            let accepted: [Range<Int>]
            if source.preserves(value: value, removing: escapes) {
                accepted = escapes
            } else {
                // A group of unescaped double quotes can become a closing delimiter.
                let independent = escapes.filter { escape in
                    if source[escape.upperBound] == UInt8(ascii: "'") {
                        return true
                    }
                    let delimiters = [UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "#")]
                    return !delimiters.contains(source[escape.lowerBound - 1])
                        && !delimiters.contains(source[escape.upperBound + 1])
                }
                guard !independent.isEmpty, independent.count < escapes.count,
                      source.preserves(value: value, removing: independent) else { return }
                accepted = independent
            }
            violations.append(contentsOf: accepted.map { start.advanced(by: $0.lowerBound) })
        }
    }
}

private extension TokenSyntax {
    func quoteEscapes(offset: Int, hashes: Int, checkDouble: Bool) -> [Range<Int>] {
        let bytes = Array(text.utf8)
        var escapes = [Range<Int>]()
        var index = 0
        while index < bytes.count {
            let start = index
            index += 1
            guard bytes[start] == UInt8(ascii: "\\") else { continue }
            let next = index + hashes
            guard next < bytes.count, bytes[index..<next].allSatisfy({ $0 == UInt8(ascii: "#") }) else { continue }
            let quote = bytes[next]
            if quote == UInt8(ascii: "'") || (checkDouble && quote == UInt8(ascii: "\"")) {
                escapes.append((offset + start)..<(offset + next))
            }
            index = next + 1
        }
        return escapes
    }
}

private extension [UInt8] {
    func preserves(value: String, removing escapes: [Range<Int>]) -> Bool {
        var rewritten = [UInt8]()
        rewritten.reserveCapacity(count)
        var cursor = startIndex
        for escape in escapes {
            rewritten.append(contentsOf: self[cursor..<escape.lowerBound])
            cursor = escape.upperBound
        }
        rewritten.append(contentsOf: self[cursor...])
        guard let source = String(bytes: rewritten, encoding: .utf8) else { return false }
        let tree = Parser.parse(source: source)
        guard !tree.hasError, let literal = tree.statements.onlyElement?.item.as(StringLiteralExprSyntax.self),
              literal.trimmedDescription.utf8.elementsEqual(rewritten), let decoded = literal.representedLiteralValue
        else { return false }
        return decoded.utf8.elementsEqual(value.utf8)
    }
}
