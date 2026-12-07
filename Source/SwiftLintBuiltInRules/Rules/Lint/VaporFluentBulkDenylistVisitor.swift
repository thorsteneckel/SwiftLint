import Foundation
import SwiftSyntax

/// Collects only the exact, straight-line shape whose semantic links are checked by the analyzer.
final class VaporFluentBulkDenylistVisitor: SyntaxVisitor {
    struct Candidate {
        let captures: [String: AbsolutePosition]
        let excludedKey: String
        let post: AbsolutePosition?
    }

    private(set) var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionDeclSyntax) {
        guard !Self.isInsideUnverifiedBranch(Syntax(node)), let statements = node.body?.statements else { return }
        collect(statements, post: nil)
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        guard !Self.isInsideUnverifiedBranch(Syntax(node)), let call = node.parent?.as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self),
              method.declName.baseName.text == "post",
              let item = call.parent?.as(CodeBlockItemSyntax.self),
              let list = item.parent?.as(CodeBlockItemListSyntax.self),
              let body = list.parent?.as(CodeBlockSyntax.self),
              body.parent?.is(FunctionDeclSyntax.self) == true,
              !list.prefix(while: { $0.position < item.position }).contains(where: { previous in
                  previous.item.is(ReturnStmtSyntax.self) || previous.item.is(ThrowStmtSyntax.self) ||
                      previous.item.is(GuardStmtSyntax.self) || previous.item.is(IfExprSyntax.self) ||
                      previous.item.is(SwitchExprSyntax.self) || previous.item.is(IfConfigDeclSyntax.self) ||
                      previous.item.is(ForStmtSyntax.self) || previous.item.is(WhileStmtSyntax.self) ||
                      previous.item.is(RepeatStmtSyntax.self) || previous.item.is(DeferStmtSyntax.self) ||
                      previous.item.is(DoStmtSyntax.self)
              }) else { return }
        collect(node.statements, post: method.declName.baseName.positionAfterSkippingLeadingTrivia)
    }

    static func isInsideUnverifiedBranch(_ node: Syntax) -> Bool {
        var current: Syntax? = node
        while let child = current, let parent = child.parent {
            if parent.is(IfConfigClauseSyntax.self) {
                return true
            }
            if let branch = parent.as(IfExprSyntax.self),
               let condition = branch.conditions.onlyElement?.condition.as(BooleanLiteralExprSyntax.self) {
                if child.id == branch.body.id, condition.literal.tokenKind == .keyword(.false) {
                    return true
                }
                if let elseBody = branch.elseBody, child.id == elseBody.id,
                   condition.literal.tokenKind == .keyword(.true) {
                    return true
                }
            }
            current = parent
        }
        return false
    }

    private func collect(_ statements: CodeBlockItemListSyntax, post: AbsolutePosition?) {
        guard statements.count == 5 || statements.count == 6 else { return }
        let source = statements.description
        guard let regex = try? NSRegularExpression(pattern: Self.pattern, options: [.allowCommentsAndWhitespace]),
              let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) else { return }
        let keys = [
            "dataDecl",
            "request",
            "content",
            "decode",
            "writableDecl",
            "dataRef",
            "filter",
            "filterArg",
            "inequality",
            "pairsDecl",
            "writableRef",
            "map",
            "fieldKey",
            "mapArg1",
            "bind",
            "mapArg2",
            "valuesDecl",
            "dictionary",
            "pairsRef",
            "model",
            "query",
            "requestRef",
            "database",
            "set",
            "valuesRef",
            "update",
        ]
        var captures: [String: AbsolutePosition] = [:]
        for key in keys {
            guard let range = Range(match.range(withName: key), in: source) else { return }
            let offset = statements.position.utf8Offset + source[..<range.lowerBound].utf8.count
            captures[key] = AbsolutePosition(utf8Offset: offset)
        }
        guard let keyRange = Range(match.range(withName: "excludedKey"), in: source) else { return }
        candidates.append(Candidate(captures: captures, excludedKey: String(source[keyRange]), post: post))
    }

    // Any other statements, expressions, escaping, closures or control flow are intentionally excluded.
    private static let pattern = #"""
        \A\s*let\s+(?<dataDecl>[A-Za-z_][A-Za-z0-9_]*)\s*=\s*try\s+
        (?<request>[A-Za-z_][A-Za-z0-9_]*)\.(?<content>content)\.(?<decode>decode)
        \(\s*\[\s*String\s*:\s*String\s*\]\.self\s*\)\s*
        let\s+(?<writableDecl>[A-Za-z_][A-Za-z0-9_]*)\s*=\s*(?<dataRef>[A-Za-z_][A-Za-z0-9_]*)
        \.(?<filter>filter)\s*\{\s*(?<filterArg>\$0)\.key\s*(?<inequality>!=)\s*
        "(?<excludedKey>[A-Za-z_][A-Za-z0-9_]*)"\s*\}\s*
        let\s+(?<pairsDecl>[A-Za-z_][A-Za-z0-9_]*)\s*=\s*(?<writableRef>[A-Za-z_][A-Za-z0-9_]*)
        \.(?<map>map)\s*\{\s*\(\s*FieldKey\.(?<fieldKey>string)\(\s*(?<mapArg1>\$0)\.key\s*\)\s*,\s*
        DatabaseQuery\.Value\.(?<bind>bind)\(\s*(?<mapArg2>\$0)\.value\s*\)\s*\)\s*\}\s*
        let\s+(?<valuesDecl>[A-Za-z_][A-Za-z0-9_]*)\s*=\s*Dictionary\((?<dictionary>uniqueKeysWithValues)\s*:\s*
        (?<pairsRef>[A-Za-z_][A-Za-z0-9_]*)\s*\)\s*
        try\s+await\s+(?<model>[A-Za-z_][A-Za-z0-9_]*)\.(?<query>query)\(\s*on\s*:\s*
        (?<requestRef>[A-Za-z_][A-Za-z0-9_]*)\.(?<database>db)\s*\)\.(?<set>set)\(\s*
        (?<valuesRef>[A-Za-z_][A-Za-z0-9_]*)\s*\)\.(?<update>update)\(\s*\)\s*
        (?:return\s+\.ok\s*)?\z
        """#
}
