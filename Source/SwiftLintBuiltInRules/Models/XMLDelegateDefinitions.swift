import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Finds a final delegate defined in the same source file, with a strong reference kept through parse().
final class XMLDelegateDefinitions: SyntaxVisitor {
    private var classes = [ClassDeclSyntax]()
    private var extensions = [ExtensionDeclSyntax]()

    override func visitPost(_ node: ClassDeclSyntax) {
        if node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.final) }) {
            classes.append(node)
        }
    }

    override func visitPost(_ node: ExtensionDeclSyntax) { extensions.append(node) }

    func methods(for trace: XMLParserTrace, types: SourceKitExpressionTypes) -> [FunctionDeclSyntax]? {
        guard let reference = trace.settings["delegate"]?.as(DeclReferenceExprSyntax.self),
              reference.baseName.text == "self" || trace.origins.constants.initializer(
                  for: reference.baseName, in: trace.path, arguments: trace.arguments
              ) != nil,
              let type = types[reference], retained(reference, across: trace),
              let owner = classes.first(where: { declaration in
                  guard type.hasSuffix("." + declaration.name.text) else { return false }
                  return ResolvedSymbolPath(at: declaration.name, in: trace.path, compilerArguments: trace.arguments)?
                      .components.joined(separator: ".") == type
              }) else { return nil }
        var members = Array(owner.memberBlock.members)
        for ext in extensions {
            guard let name = ext.extendedType.lastToken(viewMode: .sourceAccurate), name.text == owner.name.text,
                  ResolvedSymbolPath(at: name, in: trace.path, compilerArguments: trace.arguments)?
                      .components.joined(separator: ".") == type else { continue }
            members.append(contentsOf: ext.memberBlock.members)
        }
        return members.compactMap { $0.decl.as(FunctionDeclSyntax.self) }
    }

    private func retained(_ reference: DeclReferenceExprSyntax, across trace: XMLParserTrace) -> Bool {
        guard let item = trace.parseName.parent?.ancestorItem, let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let usr = Self.usr(reference.baseName, trace: trace) else { return false }
        let next = list.first { $0.position > item.position }
        if let result = next?.item.as(ReturnStmtSyntax.self)?.expression?.as(MemberAccessExprSyntax.self),
           let base = result.base?.as(DeclReferenceExprSyntax.self)?.baseName, Self.usr(base, trace: trace) == usr {
            return true
        }
        if let call = next?.item.as(FunctionCallExprSyntax.self), keeps(call, usr: usr, trace: trace) {
            return true
        }
        return list.prefix { $0.position < item.position }.contains { entry in
            guard let statement = entry.item.as(DeferStmtSyntax.self), let only = statement.body.statements.onlyElement,
                  let call = only.item.as(FunctionCallExprSyntax.self) else { return false }
            return keeps(call, usr: usr, trace: trace)
        }
    }

    private func keeps(_ call: FunctionCallExprSyntax, usr: String, trace: XMLParserTrace) -> Bool {
        guard let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              name.text == "withExtendedLifetime",
              let arg = call.arguments.first?.expression.as(DeclReferenceExprSyntax.self)?.baseName,
              Self.usr(arg, trace: trace) == usr, let info = Self.info(name, trace: trace) else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true && info["key.modulename"]?.isEqualTo("Swift") == true &&
            info["key.name"]?.isEqualTo("withExtendedLifetime(_:_:)") == true
    }

    static func implements(_ function: FunctionDeclSyntax, selector: String, trace: XMLParserTrace) -> Bool {
        let values = info(function.name, trace: trace)?["key.overrides"]
        guard let overrides = values as? [[String: any SourceKitRepresentable]]
        else { return false }
        return overrides.contains { $0["key.usr"]?.isEqualTo("c:objc(pl)NSXMLParserDelegate(im)" + selector) == true }
    }

    static func usr(_ token: TokenSyntax, trace: XMLParserTrace) -> String? {
        info(token, trace: trace)?["key.usr"] as? String
    }

    private static func info(_ token: TokenSyntax, trace: XMLParserTrace) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: trace.path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia),
            arguments: trace.arguments
        ).sendIfNotDisabled()
    }
}

private extension Syntax {
    var ancestorItem: CodeBlockItemSyntax? {
        var node: Syntax? = self
        while let current = node {
            if let item = current.as(CodeBlockItemSyntax.self) {
                return item
            }
            node = current.parent
        }
        return nil
    }
}
