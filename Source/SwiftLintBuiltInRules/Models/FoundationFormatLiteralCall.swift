import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A literal argument to a potential Foundation String(format:) initializer.
struct FoundationFormatLiteralCall {
    let literal: String
    let formatPosition: AbsolutePosition
    let calleePosition: AbsolutePosition
    let arguments: LabeledExprListSyntax.SubSequence

    static func candidates(in file: SwiftLintFile) -> [Self] {
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.calls
    }

    func resolvesToFoundation(in file: SwiftLintFile, compilerArguments: [String]) -> Bool {
        guard let path = file.path else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(calleePosition), arguments: compilerArguments
        )
        guard let response = try? request.sendIfNotDisabled() else { return false }
        let secondary = response["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([response] + secondary).contains { symbol in
            guard symbol["key.is_system"]?.isEqualTo(true) == true, symbol["key.modulename"] as? String == "Foundation",
                  let usr = symbol["key.usr"] as? String else { return false }
            return usr.hasPrefix("s:SS10FoundationE6format")
        }
    }

    private final class Visitor: SyntaxVisitor {
        var calls = [FoundationFormatLiteralCall]()

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.trailingClosure == nil, let first = node.arguments.first, first.label?.text == "format",
                  let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate),
                  ["String", "init"].contains(callee.text),
                  let literal = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue
            else { return .visitChildren }
            calls.append(FoundationFormatLiteralCall(
                literal: literal, formatPosition: first.expression.positionAfterSkippingLeadingTrivia,
                calleePosition: callee.positionAfterSkippingLeadingTrivia, arguments: node.arguments.dropFirst()
            ))
            return .visitChildren
        }
    }
}
