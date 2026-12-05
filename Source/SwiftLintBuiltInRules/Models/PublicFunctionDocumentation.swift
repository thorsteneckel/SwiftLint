import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

/// Resolves public functions in the active compilation, including their documented result type.
struct PublicFunctionDocumentation {
    struct Fragment: Decodable {
        let spelling: String
        let preciseIdentifier: String?
    }

    let position: AbsolutePosition
    let result: [Fragment]
    let lines: [String]
    let renderedXML: String?

    static func collect<C: RuleConfiguration>(
        in file: SwiftLintFile,
        arguments: [String],
        configuration: C,
        returnNames: Set<String>,
        requiringDocumentation: Bool = false
    ) -> [Self] {
        guard let path = file.path else { return [] }
        let visitor = Visitor(configuration: configuration, file: file)
        visitor.returnNames = returnNames
        visitor.requiringDocumentation = requiringDocumentation
        visitor.walk(file.syntaxTree)
        return visitor.functions.compactMap { function in
            let ancestors = sequence(first: Syntax(function), next: \.parent)
            for decl in ancestors {
                let attributes = decl.asProtocol((any WithAttributesSyntax).self)?.attributes
                let names = attributes?.compactMap { $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription }
                if names?.contains("_spi") == true {
                    return nil
                }
                if let ext = decl.as(ExtensionDeclSyntax.self) {
                    guard let owner = ext.extendedType.as(IdentifierTypeSyntax.self)?.name,
                          let graph = lookup(owner, at: path, arguments: arguments),
                          graph.symbol.pathComponents.count == 1 else { return nil }
                }
            }
            guard let hit = lookup(function.name, at: path, arguments: arguments, declaration: true),
                  let result = hit.symbol.functionSignature?.returns,
                  !hit.inheritsDocumentation else { return nil }
            return Self(position: function.name.positionAfterSkippingLeadingTrivia, result: result,
                        lines: hit.symbol.docComment?.lines.map(\.text) ?? [], renderedXML: hit.renderedXML)
        }
    }

    private static func lookup(_ token: TokenSyntax, at path: URL, arguments: [String], declaration: Bool = false)
        -> Lookup? {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.cursorinfo"),
            "key.name": path.filepath,
            "key.sourcefile": path.filepath,
            "key.offset": Int64(token.positionAfterSkippingLeadingTrivia.utf8Offset),
            "key.compilerargs": arguments,
            "key.cancel_on_subsequent_request": 0,
            "key.retrieve_symbol_graph": 1,
        ])
        guard let response = try? request.sendIfNotDisabled(), let usr = response["key.usr"] as? String,
              let json = response["key.symbol_graph"] as? String,
              let graph = try? JSONDecoder().decode(Graph.self, from: Data(json.utf8)),
              let symbol = graph.symbols.first(where: { $0.identifier.precise == usr }),
              ["public", "open"].contains(symbol.accessLevel) else { return nil }
        if declaration {
            guard path.matchesSourceKitFilePath(response["key.filepath"] as? String),
                  response["key.offset"] as? Int64 == Int64(token.positionAfterSkippingLeadingTrivia.utf8Offset) else {
                return nil
            }
        }
        let inherited = response["key.overrides"] != nil ||
            graph.relationships.contains { $0.source == usr && $0.sourceOrigin != nil }
        let xml = response["key.doc.full_as_xml"] as? String
        return Lookup(symbol: symbol, inheritsDocumentation: inherited, renderedXML: xml)
    }
}

private extension PublicFunctionDocumentation {
    final class Visitor<C: RuleConfiguration>: EffectiveAccessControlSyntaxVisitor<C> {
        var returnNames = Set<String>()
        var requiringDocumentation = false
        var functions = [FunctionDeclSyntax]()

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            guard effectiveAccessControlLevel(for: node.modifiers) >= .public,
                  !requiringDocumentation || node.leadingTrivia.contains(where: isDocumentation) else {
                return .skipChildren
            }
            let type = node.signature.returnClause?.type
            let name = type?.as(IdentifierTypeSyntax.self)?.name ?? type?.as(MemberTypeSyntax.self)?.name
            let isVoid = type == nil || type?.as(TupleTypeSyntax.self)?.elements.isEmpty == true
            if returnNames.contains(name?.text ?? (isVoid ? "Void" : "")) {
                functions.append(node)
            }
            return .skipChildren
        }

        private func isDocumentation(_ piece: TriviaPiece) -> Bool {
            switch piece {
            case .docLineComment, .docBlockComment: true
            default: false
            }
        }

        override func visit(_: CodeBlockSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }

    struct Lookup {
        let symbol: Graph.Symbol
        let inheritsDocumentation: Bool
        let renderedXML: String?
    }
}

private struct Graph: Decodable {
    struct Identifier: Decodable { let precise: String }
    struct Line: Decodable { let text: String }
    struct Comment: Decodable { let lines: [Line] }
    struct Signature: Decodable { let returns: [PublicFunctionDocumentation.Fragment] }
    struct Origin: Decodable {}
    struct Relationship: Decodable {
        let source: String
        let sourceOrigin: Origin?
    }
    struct Symbol: Decodable {
        let accessLevel: String
        let identifier: Identifier
        let pathComponents: [String]
        let functionSignature: Signature?
        let docComment: Comment?
    }

    let symbols: [Symbol]
    let relationships: [Relationship]
}
