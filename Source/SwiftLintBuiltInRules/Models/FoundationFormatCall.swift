import SwiftLintCore
import SwiftSyntax

/// A Foundation format candidate with both the format and the supplied argument list visible.
struct FoundationFormatCall {
    let initializer: FoundationFormatLiteralCall
    let format: FoundationFormatString
    let values: [ExprSyntax]

    static func candidates(in file: SwiftLintFile) -> [Self] {
        FoundationFormatLiteralCall.candidates(in: file).compactMap(Self.init)
    }

    private init?(_ initializer: FoundationFormatLiteralCall) {
        guard let format = FoundationFormatString(initializer.literal) else { return nil }
        self.initializer = initializer
        self.format = format
        var arguments = initializer.arguments
        if arguments.first?.label?.text == "locale" {
            arguments = arguments.dropFirst()
        }
        if let only = arguments.onlyElement, only.label?.text == "arguments",
           let array = only.expression.as(ArrayExprSyntax.self) {
            values = array.elements.map(\.expression)
        } else {
            guard arguments.allSatisfy({ $0.label == nil }) else { return nil }
            values = arguments.map(\.expression)
        }
    }
}
