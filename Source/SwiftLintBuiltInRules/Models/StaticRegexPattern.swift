import Foundation
import SwiftParser
import SwiftSyntax

/// A native regex literal or a constant Swift string passed directly to a known regex initializer.
struct StaticRegexPattern {
    enum Dialect {
        case swift
        case icu
    }

    let text: String
    let dialect: Dialect
    private let icuOptions: NSRegularExpression.Options
    var ignoresWhitespace: Bool { icuOptions.contains(.allowCommentsAndWhitespace) }
    let position: AbsolutePosition

    init?(_ literal: RegexLiteralExprSyntax) {
        guard !literal.hasError, literal.openingPounds?.text == literal.closingPounds?.text,
              case let .regexLiteralPattern(pattern) = literal.regex.tokenKind else { return nil }
        // Multiline Swift literals have their own lexical mode, including end-of-line comments.
        guard !pattern.contains(where: \.isNewline) else { return nil }
        if let pounds = literal.openingPounds?.text, pattern.contains("\\" + pounds + "(") {
            return nil
        }
        text = pattern
        dialect = .swift
        icuOptions = []
        position = literal.positionAfterSkippingLeadingTrivia
    }

    init?(_ call: FunctionCallExprSyntax, allowedOptions: NSRegularExpression.Options = .allowCommentsAndWhitespace) {
        guard !call.hasError, call.trailingClosure == nil, let first = call.arguments.first,
              let literal = first.expression.as(StringLiteralExprSyntax.self),
              let pattern = literal.representedLiteralValue else { return nil }
        switch call.calledExpression.trimmedDescription {
        case "Regex", "Regex.init", "Regex<AnyRegexOutput>", "Regex<AnyRegexOutput>.init":
            guard call.arguments.count == 1, first.label == nil else { return nil }
            dialect = .swift
            icuOptions = []
        case "NSRegularExpression", "NSRegularExpression.init",
             "Foundation.NSRegularExpression", "Foundation.NSRegularExpression.init":
            guard first.label?.text == "pattern", let options = Self.icuOptions(for: call.arguments),
                  options.isSubset(of: allowedOptions) else { return nil }
            dialect = .icu
            icuOptions = options
        default:
            return nil
        }
        text = pattern
        position = literal.positionAfterSkippingLeadingTrivia
    }

    private static let optionNames: [String: NSRegularExpression.Options] = [
        "allowCommentsAndWhitespace": .allowCommentsAndWhitespace,
        "anchorsMatchLines": .anchorsMatchLines,
        "caseInsensitive": .caseInsensitive,
        "dotMatchesLineSeparators": .dotMatchesLineSeparators,
        "ignoreMetacharacters": .ignoreMetacharacters,
        "useUnicodeWordBoundaries": .useUnicodeWordBoundaries,
        "useUnixLineSeparators": .useUnixLineSeparators,
    ]

    static let allICUOptions = NSRegularExpression.Options(optionNames.values)

    private static func icuOptions(for arguments: LabeledExprListSyntax) -> NSRegularExpression.Options? {
        if arguments.count == 1 {
            return []
        }
        guard arguments.count == 2, let options = arguments.last, options.label?.text == "options" else { return nil }
        let elements = options.expression.as(ArrayExprSyntax.self)?.elements
        let expressions = elements?.map(\.expression) ?? [options.expression]
        var result: NSRegularExpression.Options = []
        for expression in expressions {
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  [nil, "NSRegularExpression.Options", "Foundation.NSRegularExpression.Options"]
                      .contains(member.base?.trimmedDescription),
                  let option = optionNames[member.declName.baseName.text] else { return nil }
            result.insert(option)
        }
        return result
    }

    /// Number of capture groups in a valid Foundation pattern, excluding the match itself.
    var foundationCaptureCount: Int? {
        foundationRegex(for: text)?.numberOfCaptureGroups
    }

    /// Compile in the Foundation pattern's original option set.
    func foundationRegex(for pattern: String) -> NSRegularExpression? {
        guard dialect == .icu else { return nil }
        return try? NSRegularExpression(pattern: pattern, options: icuOptions)
    }

    /// Validate candidate patterns in their own engine. No pattern is matched against input.
    var isValid: Bool {
        switch dialect {
        case .swift:
            return (try? Regex<AnyRegexOutput>(text)) != nil
        case .icu:
            return foundationCaptureCount != nil
        }
    }
}
