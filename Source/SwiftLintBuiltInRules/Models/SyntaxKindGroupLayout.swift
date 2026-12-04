import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// Reads the generated category initializer identified by the client's compiler.
enum SyntaxKindGroupLayout {
    static func members(
        of group: String, at offset: ByteCount, in virtual: URL, contents: String, arguments: [String]
    ) -> Set<String>? {
        let request = Request.cursorInfoWithoutSymbolGraph(file: virtual.filepath, offset: offset, arguments: arguments)
        guard let response = try? request.sendIfNotDisabled(),
              response["key.modulename"]?.isEqualTo("SwiftSyntax") == true,
              response["key.name"]?.isEqualTo(group) == true,
              let file = response["key.filepath"] as? String, file.hasSuffix(".swift"),
              let position = response["key.offset"] as? Int64 else { return nil }
        let source = file == virtual.filepath ? contents : try? String(contentsOfFile: file, encoding: .utf8)
        guard let source, (0..<source.utf8.count).contains(Int(position)),
              let token = Parser.parse(source: source).token(at: AbsolutePosition(utf8Offset: Int(position))),
              let decl = token.parent?.as(StructDeclSyntax.self), decl.name.id == token.id, token.text == group
        else { return nil }
        let initializers = decl.memberBlock.members.compactMap { $0.decl.as(InitializerDeclSyntax.self) }
        return initializers.compactMap(members).onlyElement
    }

    private static func members(_ initializer: InitializerDeclSyntax) -> Set<String>? {
        guard initializer.optionalMark?.text == "?",
              let parameter = initializer.signature.parameterClause.parameters.onlyElement,
              parameter.firstName.text == "_", let node = parameter.secondName?.text,
              parameter.type.tokens(viewMode: .sourceAccurate).map(\.text).suffix(2) == ["some", "SyntaxProtocol"],
              let item = initializer.body?.statements.onlyElement?.item,
              let selection = item.as(SwitchExprSyntax.self) ??
                item.as(ExpressionStmtSyntax.self)?.expression.as(SwitchExprSyntax.self),
              selection.subject.tokens(viewMode: .sourceAccurate).map(\.text) == [node, ".", "raw", ".", "kind"],
              selection.cases.count == 2, let success = selection.cases.first?.as(SwitchCaseSyntax.self),
              let choices = success.label.as(SwitchCaseLabelSyntax.self),
              success.statements.tokens(viewMode: .sourceAccurate).map(\.text) == assignment(node),
              let failure = selection.cases.last?.as(SwitchCaseSyntax.self),
              failure.label.is(SwitchDefaultLabelSyntax.self),
              failure.statements.tokens(viewMode: .sourceAccurate).map(\.text) == ["return", "nil"] else { return nil }
        let names = choices.caseItems.compactMap { item -> String? in
            guard item.whereClause == nil else { return nil }
            let tokens = item.pattern.tokens(viewMode: .sourceAccurate).map(\.text)
            return tokens.count == 2 && tokens[0] == "." ? tokens[1] : nil
        }
        guard names.count == choices.caseItems.count, !names.isEmpty else { return nil }
        return Set(names)
    }

    private static func assignment(_ node: String) -> [String] {
        ["self", ".", "_syntaxNode", "=", node, ".", "_syntaxNode"]
    }
}
