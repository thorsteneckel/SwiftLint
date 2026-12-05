import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A standard throwing regex initializer with a source-literal pattern.
struct StandardRegexConstruction {
    private static let dynamic = "s:17_StringProcessing5RegexVA2A03AnyC6OutputVRszlEyACyAEGSSKcfc"
    private static let typed = "s:17_StringProcessing5RegexV_2asACyxGSS_xmtKcfc"
    private static let erasure = "s:17_StringProcessing5RegexVA2A03AnyC6OutputVRszlEyACyAEGACyqd__Gclufc"

    let call: FunctionCallExprSyntax
    let name: TokenSyntax
    let expression: ExprSyntax
    private let pattern: String

    init?(_ call: FunctionCallExprSyntax) {
        guard let first = call.arguments.first, first.label == nil,
              let text = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              call.arguments.count == 1 || (call.arguments.count == 2 && call.arguments.last?.label?.text == "as"),
              call.trailingClosure == nil, !text.contains(where: \.isNewline) else { return nil }
        let callee = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ?? call.calledExpression
        guard let name = callee.as(DeclReferenceExprSyntax.self)?.baseName ??
            callee.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
        self.call = call
        self.name = name
        pattern = text
        if let attempt = call.parent?.as(TryExprSyntax.self) {
            guard attempt.questionOrExclamationMark?.tokenKind != .postfixQuestionMark else { return nil }
            expression = ExprSyntax(attempt)
        } else {
            expression = ExprSyntax(call)
        }
    }

    var isStoredOrReturned: Bool {
        expression.parent?.is(InitializerClauseSyntax.self) == true ||
            expression.parent?.is(ReturnStmtSyntax.self) == true
    }

    func usesStandardInitializer(in path: URL, arguments: [String]) -> Bool {
        Self.usesStandardInitializer(at: name, in: path, arguments: arguments)
    }

    static func usesStandardInitializer(at name: TokenSyntax, in path: URL, arguments: [String]) -> Bool {
        let ids = symbols(at: name.positionAfterSkippingLeadingTrivia.utf8Offset, in: path, arguments: arguments)
        return ids.contains(dynamic) || ids.contains(typed)
    }

    func literal(in path: URL, arguments: [String]) -> String? {
        guard usesStandardInitializer(in: path, arguments: arguments) else { return nil }
        var pounds = "#"
        while pattern.contains("/" + pounds) || pattern.contains("\\" + pounds + "(") {
            pounds.append("#")
        }
        let source = pounds + "/" + pattern + "/" + pounds
        let parsed = Parser.parse(source: source)
        guard !parsed.hasError, let literal = parsed.statements.onlyElement?.item.as(RegexLiteralExprSyntax.self),
              let checked = StaticRegexPattern(literal), checked.text.utf8.elementsEqual(pattern.utf8), checked.isValid
        else { return nil }
        return source
    }

    func verifiedReplacement(
        literal: String, result: String, file: SwiftLintFile, path: URL, arguments: [String]
    ) -> String? {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let erased = result == "Swift.Regex<Swift.AnyRegexOutput>" ||
            result == "_StringProcessing.Regex<_StringProcessing.AnyRegexOutput>"
        let replacement = erased ? "Swift.Regex<Swift.AnyRegexOutput>(\(literal))" : literal
        var bytes = Array(file.contents.utf8)
        bytes.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: bytes, encoding: .utf8) else { return nil }
        let verified = path.withTypeCheckedBuffer(contents: source, compilerArguments: arguments) { virtual, inputs in
            let type = SourceKitExpressionTypes(file: virtual, compilerArguments: inputs)
            guard type[start..<(start + replacement.utf8.count)] == result else { return false }
            return !erased || Self.symbols(at: start + "Swift.".utf8.count, in: virtual, arguments: inputs)
                .contains(Self.erasure)
        }
        return verified ? replacement : nil
    }

    static func symbols(at offset: Int, in path: URL, arguments: [String]) -> Set<String> {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(offset), arguments: arguments
        )
        guard let response = try? request.sendIfNotDisabled() else { return [] }
        let symbol = SourceKittenDictionary(response)
        return Set(([symbol] + symbol.secondarySymbols).compactMap(\.symbolIdentifier))
    }
}
