import Foundation
import SwiftLintCore
import SwiftSyntax

/// Direct Unicode confusables mappings with printable ASCII targets, restricted to the configured source context.
struct UnicodeConfusableScanner {
    let allowedWords: Set<String>
    let allowedScalars: Set<String>
    let checkPunctuation: Bool

    func findings(in text: String, at start: AbsolutePosition) -> [ReasonedRuleViolation] {
        let scalars = text.unicodeScalars
        guard scalars.contains(where: { !$0.isASCII }) else { return [] }
        var result = [ReasonedRuleViolation]()
        var index = scalars.startIndex
        var position = start
        while index < scalars.endIndex {
            let beginning = index
            let wordStart = position
            while index < scalars.endIndex, Self.isWordScalar(scalars[index]) {
                position = position.advanced(by: scalars[index].utf8.count)
                scalars.formIndex(after: &index)
            }
            if beginning < index {
                let word = scalars[beginning..<index]
                if word.contains(where: Self.isASCIILetterOrDigit), !allowedWords.contains(String(word)),
                   word.allSatisfy({ $0.isASCII || Self.hasASCIIWordTarget($0) }) {
                    var offset = wordStart
                    for scalar in word {
                        if let finding = finding(for: scalar, at: offset) {
                            result.append(finding)
                        }
                        offset = offset.advanced(by: scalar.utf8.count)
                    }
                }
            } else {
                let scalar = scalars[index]
                if checkPunctuation, let finding = finding(for: scalar, at: position) {
                    result.append(finding)
                }
                position = position.advanced(by: scalar.utf8.count)
                scalars.formIndex(after: &index)
            }
        }
        return result
    }

    private func finding(for scalar: Unicode.Scalar, at position: AbsolutePosition) -> ReasonedRuleViolation? {
        guard !scalar.isASCII, let equivalent = Self.mappings[scalar],
              !allowedScalars.contains(String(scalar)), !allowedScalars.contains(Self.codePoint(scalar))
        else { return nil }
        let target = equivalent.unicodeScalars.map(Self.codePoint).joined(separator: " ")
        let reason = "\(Self.codePoint(scalar)) resembles \(equivalent.debugDescription) (\(target))"
        return ReasonedRuleViolation(position: position, reason: reason)
    }

    private static func isWordScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil ||
            [.nonspacingMark, .spacingMark, .enclosingMark].contains(scalar.properties.generalCategory)
    }

    private static func isASCIILetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (scalar.properties.isAlphabetic || scalar.properties.numericType == .decimal)
    }

    private static func hasASCIIWordTarget(_ scalar: Unicode.Scalar) -> Bool {
        mappings[scalar]?.unicodeScalars.allSatisfy(isASCIILetterOrDigit) == true
    }

    private static func codePoint(_ scalar: Unicode.Scalar) -> String {
        String(format: "U+%04X", scalar.value)
    }

    static let mappings: [Unicode.Scalar: String] = {
        var result = [Unicode.Scalar: String]()
        var target = ""
        for field in unicodeConfusableASCIIData.split(whereSeparator: \.isWhitespace) {
            if field.first == "=" {
                let values = field.dropFirst().split(separator: "+").compactMap { UInt32($0, radix: 16) }
                target = String(String.UnicodeScalarView(values.compactMap(Unicode.Scalar.init)))
            } else if let value = UInt32(field, radix: 16), let scalar = Unicode.Scalar(value) {
                result[scalar] = target
            }
        }
        return result
    }()
}
