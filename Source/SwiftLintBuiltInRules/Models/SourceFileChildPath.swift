import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Recognizes source-relative path construction only when the compiler selected a filesystem consumer.
struct SourceFileChildPath {
    let constants: FileLocalConstants
    let symbols: FoundationFileSymbols
    let types: SourceKitExpressionTypes

    func diagnostic(for call: FunctionCallExprSyntax) -> (token: TokenSyntax, reason: String)? {
        guard let argument = pathArgument(call), let expression = resolve(argument),
              let join = joinedPath(expression), validSuffix(join.suffix),
              let base = resolve(join.base), types[base] == "Swift.String" else { return nil }
        if isFileMacro(base) {
            return (join.token, "Treat #filePath as a source file and append the child to its containing directory")
        }
        guard isSourceParent(base) else { return nil }
        return (join.token, "Append the child to the source directory with a file URL or FilePath component API")
    }

    private func resolve(_ expression: ExprSyntax) -> ExprSyntax? {
        var seen = Set<Int>()
        var current = expression
        while let value = constants.value(of: current, in: symbols.path, arguments: symbols.arguments, visited: &seen) {
            guard let tuple = value.as(TupleExprSyntax.self), let item = tuple.elements.onlyElement,
                  item.label == nil, item.trailingComma == nil else { return value }
            current = item.expression
        }
        return nil
    }

    private func pathArgument(_ call: FunctionCallExprSyntax) -> ExprSyntax? {
        let arguments = call.arguments
        guard let first = arguments.first else { return nil }
        if let label = first.label, ["filePath", "fileURLWithPath"].contains(label.text),
           arguments.allSatisfy({ $0.label?.text != "relativeTo" || $0.expression.is(NilLiteralExprSyntax.self) }),
           symbols.isFoundation(label, owner: .url, matching: { $0.hasPrefix("init(\(label.text):") }) {
            return first.expression
        }
        if arguments.count == 1, first.label == nil, types[call] == "System.FilePath",
           let name = call.calledExpression.lastToken(viewMode: .sourceAccurate), isSystemFilePathInit(name) {
            return first.expression
        }
        let methods: Set<String> = [
            "attributesOfItem(atPath:)",
            "contents(atPath:)",
            "contentsOfDirectory(atPath:)",
            "createFile(atPath:contents:attributes:)",
            "fileExists(atPath:)",
            "fileExists(atPath:isDirectory:)",
            "isExecutableFile(atPath:)",
            "isReadableFile(atPath:)",
            "isWritableFile(atPath:)",
            "removeItem(atPath:)",
        ]
        guard first.label?.text == "atPath", let member = call.calledExpression.as(MemberAccessExprSyntax.self),
              symbols.isFoundation(member.declName.baseName, owner: .manager, matching: methods.contains)
        else { return nil }
        return first.expression
    }

    private func isSystemFilePathInit(_ name: TokenSyntax) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: symbols.path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia),
            arguments: symbols.arguments
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        let secondary = info["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([info] + secondary).contains { symbol in
            symbol["key.is_system"]?.isEqualTo(true) == true &&
                symbol["key.usr"]?.isEqualTo("s:6System8FilePathVyACSScfc") == true
        }
    }

    private func joinedPath(_ expression: ExprSyntax) -> (base: ExprSyntax, suffix: String, token: TokenSyntax)? {
        if let literal = expression.as(StringLiteralExprSyntax.self) {
            let segments = literal.segments.filter { $0.as(StringSegmentSyntax.self)?.content.text.isEmpty != true }
            guard segments.count == 2, let interpolated = segments.first?.as(ExpressionSegmentSyntax.self),
                  let end = segments.last?.as(StringSegmentSyntax.self),
                  let item = interpolated.expressions.onlyElement,
                  item.label == nil, item.trailingComma == nil,
                  standard(interpolated.leftParen, "appendInterpolation(_:)"),
                  standard(interpolated.backslash, "init(stringInterpolation:)"),
                  let suffix = literal.with(\.segments, StringLiteralSegmentListSyntax([.stringSegment(end)]))
                    .representedLiteralValue else { return nil }
            return (item.expression, suffix, interpolated.backslash)
        }
        var current = expression
        var strings = [String]()
        var token: TokenSyntax?
        while let plus = current.as(InfixOperatorExprSyntax.self),
              let operation = plus.operator.as(BinaryOperatorExprSyntax.self)?.operator, operation.text == "+",
              let value = resolve(plus.rightOperand)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              standard(operation, "+(_:_:)") {
            strings.append(value)
            token = operation
            current = plus.leftOperand
        }
        guard let token else { return nil }
        return (current, strings.reversed().joined(), token)
    }

    private func validSuffix(_ suffix: String) -> Bool {
        guard suffix.first == "/", !suffix.contains("\\"), !suffix.utf8.contains(0) else { return false }
        let children = suffix.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
        return !children.isEmpty && children.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    private func isFileMacro(_ expression: ExprSyntax) -> Bool {
        guard let value = resolve(expression)?.as(MacroExpansionExprSyntax.self) else { return false }
        return value.macroName.text == "filePath" && value.arguments.isEmpty && value.leftParen == nil
    }

    private func isSourceParent(_ base: ExprSyntax) -> Bool {
        guard let member = base.as(MemberAccessExprSyntax.self), let owner = member.base else { return false }
        if member.declName.baseName.text == "deletingLastPathComponent",
           let cast = resolve(owner)?.as(AsExprSyntax.self), cast.questionOrExclamationMark == nil {
            return isFileMacro(cast.expression) && member.declName.baseName.refersToSystemSymbol(
                named: "deletingLastPathComponent", inModules: ["Foundation", "Foundation.NSPathUtilities"],
                in: symbols.path, compilerArguments: symbols.arguments
            )
        }
        guard member.declName.baseName.text == "path",
              symbols.isFoundation(member.declName.baseName, owner: .url, matching: { $0 == "path" }),
              let parent = resolve(owner)?.as(FunctionCallExprSyntax.self), parent.arguments.isEmpty,
              let deletion = parent.calledExpression.as(MemberAccessExprSyntax.self), let root = deletion.base,
              symbols.isFoundation(deletion.declName.baseName, owner: .url, matching: {
                  $0 == "deletingLastPathComponent()"
              }), let constructed = resolve(root)?.as(FunctionCallExprSyntax.self),
              let argument = constructed.arguments.onlyElement, let label = argument.label,
              ["filePath", "fileURLWithPath"].contains(label.text),
              symbols.isFoundation(label, owner: .url, matching: { $0.hasPrefix("init(\(label.text):") })
        else { return false }
        return isFileMacro(argument.expression)
    }

    private func standard(_ token: TokenSyntax, _ name: String) -> Bool {
        token.refersToStandardLibrarySymbol(named: name, in: symbols.path, compilerArguments: symbols.arguments)
    }
}
