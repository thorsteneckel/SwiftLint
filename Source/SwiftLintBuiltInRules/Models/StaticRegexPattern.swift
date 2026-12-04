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
    let ignoresWhitespace: Bool
    let position: AbsolutePosition

    init?(_ literal: RegexLiteralExprSyntax) {
        guard !literal.hasError, literal.openingPounds?.text == literal.closingPounds?.text,
              case let .regexLiteralPattern(pattern) = literal.regex.tokenKind else { return nil }
        // Multiline Swift literals have their own lexical mode, including end-of-line comments.
        guard !pattern.contains(where: \.isNewline) else { return nil }
        if let pounds = literal.openingPounds?.text, pattern.contains("\\" + pounds + "(") { return nil }
        text = pattern
        dialect = .swift
        ignoresWhitespace = false
        position = literal.positionAfterSkippingLeadingTrivia
    }

    init?(_ call: FunctionCallExprSyntax) {
        guard !call.hasError, call.trailingClosure == nil, let first = call.arguments.first,
              let literal = first.expression.as(StringLiteralExprSyntax.self),
              let pattern = literal.representedLiteralValue else { return nil }
        switch call.calledExpression.trimmedDescription {
        case "Regex", "Regex.init", "Regex<AnyRegexOutput>", "Regex<AnyRegexOutput>.init":
            guard call.arguments.count == 1, first.label == nil else { return nil }
            dialect = .swift
            ignoresWhitespace = false
        case "NSRegularExpression", "NSRegularExpression.init",
             "Foundation.NSRegularExpression", "Foundation.NSRegularExpression.init":
            guard first.label?.text == "pattern" else { return nil }
            dialect = .icu
            if call.arguments.count == 1 {
                ignoresWhitespace = false
            } else {
                guard call.arguments.count == 2, let options = call.arguments.last, options.label?.text == "options"
                else { return nil }
                switch options.expression.trimmedDescription {
                case "[]": ignoresWhitespace = false
                case ".allowCommentsAndWhitespace", "[.allowCommentsAndWhitespace]": ignoresWhitespace = true
                default: return nil
                }
            }
        default:
            return nil
        }
        text = pattern
        position = literal.positionAfterSkippingLeadingTrivia
    }

    /// Validate candidate patterns in their own engine. No pattern is matched against input.
    var isValid: Bool {
        switch dialect {
        case .swift:
            return (try? Regex<AnyRegexOutput>(text)) != nil
        case .icu:
            let options: NSRegularExpression.Options = ignoresWhitespace ? .allowCommentsAndWhitespace : []
            return (try? NSRegularExpression(pattern: text, options: options)) != nil
        }
    }
}
