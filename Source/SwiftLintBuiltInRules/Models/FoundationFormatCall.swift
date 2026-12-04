import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FoundationFormatCall {
    let position: AbsolutePosition
    let format: FoundationFormatString
    let values: [ExprSyntax]

    static func candidates(in file: SwiftLintFile) -> [Self] {
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.calls
    }

    func resolvesToFoundation(in file: SwiftLintFile, compilerArguments: [String]) -> Bool {
        guard let path = file.path else { return false }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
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
        var calls = [FoundationFormatCall]()

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard node.trailingClosure == nil, let first = node.arguments.first, first.label?.text == "format",
                  let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate),
                  ["String", "init"].contains(callee.text),
                  let literal = first.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  let format = FoundationFormatString(literal) else { return .visitChildren }
            var arguments = node.arguments.dropFirst()
            if arguments.first?.label?.text == "locale" { arguments = arguments.dropFirst() }
            let values: [ExprSyntax]
            if let only = arguments.onlyElement, only.label?.text == "arguments",
               let array = only.expression.as(ArrayExprSyntax.self) {
                values = array.elements.map(\.expression)
            } else {
                guard arguments.allSatisfy({ $0.label == nil }) else { return .visitChildren }
                values = arguments.map(\.expression)
            }
            calls.append(FoundationFormatCall(position: callee.positionAfterSkippingLeadingTrivia,
                                              format: format, values: values))
            return .visitChildren
        }
    }
}
