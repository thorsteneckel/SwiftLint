import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A format call whose key can be resolved against an explicitly supplied main-bundle catalog.
struct CatalogFormatCall {
    let table: String
    let keys: [String]
    let values: [ExprSyntax]
    let position: AbsolutePosition

    struct Context {
        let path: URL
        let arguments: [String]
        let constants: FileLocalConstants

        func value(of expression: ExprSyntax) -> ExprSyntax? {
            var visited = Set<Int>()
            return constants.value(of: expression, in: path, arguments: arguments, visited: &visited)
        }

        func isFoundation(_ token: TokenSyntax, matching matches: (String) -> Bool) -> Bool {
            let cursor = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
            )
            guard let info = try? cursor.sendIfNotDisabled() else { return false }
            let primary = SourceKittenDictionary(info)
            return ([primary] + primary.secondarySymbols).contains { symbol in
                guard symbol.value["key.is_system"]?.isEqualTo(true) == true, let module = symbol.moduleName,
                      module == "Foundation" || module.hasPrefix("Foundation."),
                      let usr = symbol.symbolIdentifier else {
                    return false
                }
                return matches(usr)
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var candidates = [FunctionCallExprSyntax]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if node.arguments.first?.label?.text == "format", node.trailingClosure == nil {
                candidates.append(node)
            }
        }
    }

    init?(_ call: FunctionCallExprSyntax, context: Context) {
        guard let format = call.arguments.first?.expression,
              let lookup = context.value(of: format)?.as(FunctionCallExprSyntax.self),
              let first = lookup.arguments.first,
              let name = lookup.calledExpression.lastToken(viewMode: .sourceAccurate),
              let table = Self.table(for: lookup, name: name, context: context),
              let keys = Self.keys(for: first.expression, context: context),
              let constructor = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              context.isFoundation(constructor, matching: { $0.hasPrefix("s:SS10FoundationE6format") })
        else { return nil }
        var remaining = call.arguments.dropFirst()
        if remaining.first?.label?.text == "locale" {
            remaining = remaining.dropFirst()
        }
        if let one = remaining.onlyElement, one.label?.text == "arguments",
           let array = context.value(of: one.expression)?.as(ArrayExprSyntax.self) {
            values = array.elements.map(\.expression)
        } else {
            guard remaining.allSatisfy({ $0.label == nil }) else { return nil }
            values = remaining.map(\.expression)
        }
        self.keys = keys
        self.table = table
        position = format.positionAfterSkippingLeadingTrivia
    }

    private static func table(for lookup: FunctionCallExprSyntax, name: TokenSyntax, context: Context) -> String? {
        let identity: (String) -> Bool
        let bundle: ExprSyntax?
        switch (name.text, lookup.arguments.first?.label?.text) {
        case ("NSLocalizedString", nil):
            identity = { $0.hasPrefix("s:10Foundation17NSLocalizedString_9tableName6bundle5value7comment") }
            bundle = lookup.arguments.first { $0.label?.text == "bundle" }?.expression
        case ("String", "localized"), ("init", "localized"):
            identity = { $0.hasPrefix("s:SS10FoundationE9localized5table6bundle6locale7comment") }
            bundle = lookup.arguments.first { $0.label?.text == "bundle" }?.expression
        case ("localizedString", "forKey"):
            identity = { $0 == "c:objc(cs)NSBundle(im)localizedStringForKey:value:table:" }
            guard let base = lookup.calledExpression.as(MemberAccessExprSyntax.self)?.base else { return nil }
            bundle = base
        default: return nil
        }
        if let bundle, !bundle.is(NilLiteralExprSyntax.self) {
            let main = "c:objc(cs)NSBundle(cpy)mainBundle"
            guard let member = context.value(of: bundle)?.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "main",
                  context.isFoundation(member.declName.baseName, matching: { $0 == main })
            else { return nil }
        }
        guard context.isFoundation(name, matching: identity) else { return nil }
        let table = lookup.arguments.first { ["table", "tableName"].contains($0.label?.text ?? "") }?.expression
        guard let table, !table.is(NilLiteralExprSyntax.self) else { return "Localizable" }
        return context.value(of: table)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
    }

    private static func keys(for expression: ExprSyntax, context: Context) -> [String]? {
        guard let value = context.value(of: expression) else { return nil }
        if let key = value.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            return [key]
        }
        func literal(_ expression: ExprSyntax) -> String? {
            context.value(of: expression)?.as(StringLiteralExprSyntax.self)?.representedLiteralValue
        }
        guard let choice = value.as(TernaryExprSyntax.self),
              let left = literal(choice.thenExpression), let right = literal(choice.elseExpression) else { return nil }
        return Array(Set([left, right])).sorted()
    }
}
