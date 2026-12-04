import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A path expansion that asks Foundation exclusively for the current home directory.
struct CurrentHomeTilde {
    let member: MemberAccessExprSyntax
    let base: ExprSyntax

    init?(_ member: MemberAccessExprSyntax) {
        guard member.declName.baseName.text == "expandingTildeInPath",
              !member.hasError, let base = member.base else { return nil }
        self.member = member
        self.base = base
    }

    func matches(
        path: URL, arguments: [String], constants: FileLocalConstants, types: SourceKitExpressionTypes, bytes: [UInt8]
    ) -> Bool {
        guard types[base] == "Foundation.NSString", types[member] == "Swift.String",
              member.declName.baseName.refersToSystemSymbol(
                  named: "expandingTildeInPath", inModules: ["Foundation.NSPathUtilities"],
                  in: path, compilerArguments: arguments
              )
        else { return false }
        var visited = Set<Int>()
        guard var value = constants.value(of: base, in: path, arguments: arguments, visited: &visited)
        else { return false }
        if let group = value.as(TupleExprSyntax.self), let only = group.elements.onlyElement,
           only.label == nil, only.trailingComma == nil { value = only.expression }
        if let cast = value.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil,
           let name = cast.type.lastToken(viewMode: .sourceAccurate),
           foundationString(name, named: "NSString", path: path, arguments: arguments) {
            value = cast.expression
        } else if let call = value.as(FunctionCallExprSyntax.self), let arg = call.arguments.onlyElement,
                  let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
                  let label = arg.label, label.text == "string",
                  foundationString(name, named: "NSString", path: path, arguments: arguments),
                  foundationString(label, named: "init(string:)", path: path, arguments: arguments) {
            value = arg.expression
        }
        guard let value = constants.value(of: value, in: path, arguments: arguments, visited: &visited),
              value.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "~",
              ["Swift.String", "Foundation.NSString"].contains(types[value]) else { return false }

        let start = member.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = member.endPositionBeforeTrailingTrivia.utf8Offset
        let replacement = "Foundation.NSHomeDirectory()"
        guard end <= bytes.count,
              let statement = Parser.parse(source: replacement).statements.onlyElement,
              let parsed = statement.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let projected = parsed.detached.with(\.leadingTrivia, .spaces(start))
        guard let lookup = projected.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) { file, args in
            let projectedTypes = SourceKitExpressionTypes(file: file, compilerArguments: args)
            return projectedTypes[projected] == "Swift.String" && lookup.refersToSystemSymbol(
                named: "NSHomeDirectory()", inModules: ["Foundation.NSPathUtilities"], in: file, compilerArguments: args
            )
        }
    }

    private func foundationString(_ name: TokenSyntax, named: String, path: URL, arguments: [String]) -> Bool {
        name.refersToSystemSymbol(
            named: named, inModules: ["Foundation.NSString"], in: path, compilerArguments: arguments
        )
    }
}
