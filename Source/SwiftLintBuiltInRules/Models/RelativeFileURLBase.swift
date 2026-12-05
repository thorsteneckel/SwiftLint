import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// A path resolver that explicitly accepts a base yet constructs its result against the process working directory.
struct RelativeFileURLBase {
    let baseName: TokenSyntax
    let call: FunctionCallExprSyntax
    let label: TokenSyntax
    let input: ExprSyntax
    let guardConditions: ConditionElementListSyntax?
    let projection: TokenSyntax?
    let parameters: Set<String>

    init?(_ node: FunctionDeclSyntax) {
        let bases = node.signature.parameterClause.parameters.filter { $0.firstName.text == "relativeTo" }
        guard node.signature.returnClause != nil, let base = bases.onlyElement,
              let name = base.secondName, name.text != "_", base.attributes.isEmpty, base.modifiers.isEmpty,
              base.type.is(IdentifierTypeSyntax.self) || base.type.is(MemberTypeSyntax.self),
              let items = node.body?.statements, (1...2).contains(items.count), let last = items.last,
              let result = last.item.as(ReturnStmtSyntax.self)?.expression ?? last.item.as(ExprSyntax.self)
        else { return nil }
        if items.count == 2 {
            guard let check = items.first?.item.as(GuardStmtSyntax.self) else { return nil }
            guardConditions = check.conditions
        } else {
            guardConditions = nil
        }
        let call: FunctionCallExprSyntax
        if let field = result.as(MemberAccessExprSyntax.self),
           ["absoluteURL", "path"].contains(field.declName.baseName.text),
           let constructed = field.base?.as(FunctionCallExprSyntax.self) {
            call = constructed
            projection = field.declName.baseName
        } else if let constructed = result.as(FunctionCallExprSyntax.self) {
            call = constructed
            projection = nil
        } else {
            return nil
        }
        guard !call.hasError, call.trailingClosure == nil, let first = call.arguments.first, let label = first.label,
              ["filePath", "fileURLWithPath"].contains(label.text),
              call.arguments.dropFirst().allSatisfy({ ["directoryHint", "isDirectory"].contains($0.label?.text) }),
              !call.tokens(viewMode: .sourceAccurate).contains(where: { token in
                  token.text == name.text && token.parent?.is(DeclReferenceExprSyntax.self) == true
              })
        else { return nil }
        self.call = call
        self.label = label
        input = first.expression
        baseName = name
        parameters = Set(node.signature.parameterClause.parameters.compactMap { parameter in
            guard parameter.attributes.isEmpty, parameter.modifiers.isEmpty,
                  parameter.type.is(IdentifierTypeSyntax.self) || parameter.type.is(MemberTypeSyntax.self)
            else { return nil }
            return (parameter.secondName ?? parameter.firstName).text
        })
    }

    func reason(symbols: FoundationFileSymbols, types: SourceKitExpressionTypes, bytes: [UInt8]) -> String? {
        guard types[call] == "Foundation.URL",
              symbols.isFoundation(label, owner: .url, matching: { $0.hasPrefix("init(\(label.text):") })
        else { return nil }
        if let projection, !symbols.isFoundation(projection, owner: .url, matching: { $0 == projection.text }) {
            return nil
        }
        var fileBase = false
        var relative = Set<String>()
        func collect(_ expr: ExprSyntax) -> Bool {
            if let logical = expr.as(InfixOperatorExprSyntax.self),
               let join = logical.operator.as(BinaryOperatorExprSyntax.self)?.operator,
               join.text == "&&", join.refersToStandardLibrarySymbol(
                   named: "&&(_:_:)", in: symbols.path, compilerArguments: symbols.arguments
               ) {
                return collect(logical.leftOperand) && collect(logical.rightOperand)
            }
            let not = expr.as(PrefixOperatorExprSyntax.self)
            if let not, not.operator.text != "!" || !not.operator.refersToStandardLibrarySymbol(
                named: "!(_:)", in: symbols.path, compilerArguments: symbols.arguments
            ) {
                return false
            }
            guard let field = (not?.expression ?? expr).as(MemberAccessExprSyntax.self), let owner = field.base,
                  let ref = owner.as(DeclReferenceExprSyntax.self)?.baseName else { return false }
            let name = field.declName.baseName
            if ref.text == baseName.text, not == nil, types[owner] == "Foundation.URL",
               symbols.isFoundation(name, owner: .url, matching: { ["isFileURL", "hasDirectoryPath"].contains($0) }) {
                if name.text == "isFileURL" {
                    fileBase = true
                }
                return true
            }
            guard parameters.contains(ref.text), types[owner] == "System.FilePath",
                  name.text == (not == nil ? "isRelative" : "isAbsolute"), name.refersToSystemSymbol(
                      named: name.text, inModules: ["System"], in: symbols.path, compilerArguments: symbols.arguments
                  ) else { return false }
            relative.insert(ref.text)
            return true
        }
        for item in guardConditions ?? [] {
            guard let value = item.condition.as(ExprSyntax.self), collect(value) else { return nil }
        }
        guard isRelativeInput(checked: relative, symbols: symbols), verified(bytes: bytes, symbols: symbols)
        else { return nil }
        if fileBase {
            return "Resolve this relative file path against \(baseName.text), the supplied base URL"
        }
        return "Validate \(baseName.text) as a file URL and use the supplied base for this relative path"
    }

    private func isRelativeInput(checked: Set<String>, symbols: FoundationFileSymbols) -> Bool {
        if let literal = input.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
            return !literal.isEmpty && !literal.hasPrefix("/") && !literal.hasPrefix("~") &&
                !literal.contains("\\") && !literal.contains(":") && !literal.utf8.contains(0)
        }
        guard let field = input.as(MemberAccessExprSyntax.self), let ref = field.base?.as(DeclReferenceExprSyntax.self),
              checked.contains(ref.baseName.text), field.declName.baseName.text == "string" else { return false }
        return field.declName.baseName.refersToSystemSymbol(
            named: "string", inModules: ["System"], in: symbols.path, compilerArguments: symbols.arguments
        )
    }

    private func verified(bytes: [UInt8], symbols: FoundationFileSymbols) -> Bool {
        let start = call.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = call.endPositionBeforeTrailingTrivia.utf8Offset
        var arguments = call.arguments.map { $0.with(\.trailingComma, nil).trimmedDescription }
        arguments.append("relativeTo: \(baseName.text)")
        let source = "\(call.calledExpression.trimmedDescription)(\(arguments.joined(separator: ", ")))"
        guard end <= bytes.count,
              let parsed = Parser.parse(source: source).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let node = parsed.detached.with(\.leadingTrivia, .spaces(start))
        guard let last = node.arguments.last, let newLabel = last.label else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: source.utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(
            text, replacing: symbols.path, compilerArguments: symbols.arguments
        ) { path, args in
            let types = SourceKitExpressionTypes(file: path, compilerArguments: args)
            return types[last.expression] == "Foundation.URL" && types[node] == "Foundation.URL" &&
                FoundationFileSymbols(path: path, arguments: args).isFoundation(newLabel, owner: .url) {
                    $0.hasPrefix("init(\(label.text):") && $0.contains("relativeTo:")
                }
        }
    }
}
