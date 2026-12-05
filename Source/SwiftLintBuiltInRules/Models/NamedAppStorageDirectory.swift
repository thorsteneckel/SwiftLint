import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

/// An explicitly named standard-directory accessor on an Apple application or its delegate.
struct NamedAppStorageDirectory {
    let expression: ExprSyntax
    let name: TokenSyntax
    let role: Directory
    let inheritance: InheritanceClauseSyntax

    enum Directory: String {
        case applicationSupportDirectory, cachesDirectory, documentDirectory

        var path: [String] {
            switch self {
            case .applicationSupportDirectory: ["Library", "Application Support"]
            case .cachesDirectory: ["Library", "Caches"]
            case .documentDirectory: ["Documents"]
            }
        }

        init?(accessor: String) {
            switch accessor {
            case "applicationSupportDirectory", "appSupportDirectory": self = .applicationSupportDirectory
            case "cachesDirectory", "cacheDirectory": self = .cachesDirectory
            case "documentDirectory", "documentsDirectory": self = .documentDirectory
            default: return nil
            }
        }
    }

    init?(function: FunctionDeclSyntax) {
        guard function.signature.parameterClause.parameters.isEmpty, let body = function.body?.statements,
              let expression = Self.result(in: body) else { return nil }
        self.init(name: function.name, expression: expression, member: Syntax(function))
    }

    init?(variable: VariableDeclSyntax) {
        guard let binding = variable.bindings.onlyElement,
              let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier else { return nil }
        let value: ExprSyntax?
        if let initial = binding.initializer?.value {
            value = initial
        } else if let body = binding.accessorBlock?.accessors.as(CodeBlockItemListSyntax.self) {
            value = Self.result(in: body)
        } else if let get = binding.accessorBlock?.accessors.as(AccessorDeclListSyntax.self)?.onlyElement,
                  get.accessorSpecifier.text == "get", let items = get.body?.statements {
            value = Self.result(in: items)
        } else {
            return nil
        }
        guard let value else { return nil }
        self.init(name: name, expression: value, member: Syntax(variable))
    }

    private init?(name: TokenSyntax, expression: ExprSyntax, member: Syntax) {
        guard let role = Directory(accessor: name.text), !expression.hasError,
              let container = Self.containingType(of: member),
              let inheritance = container.as(ClassDeclSyntax.self)?.inheritanceClause ??
                  container.as(StructDeclSyntax.self)?.inheritanceClause else { return nil }
        // Explicit test, simulator and debug branches may use a deliberately substituted home.
        let excluded = ["DEBUG", "TEST", "TESTING", "XCTest", "Testing", "simulator"]
        guard !sequence(first: member, next: \.parent).contains(where: { ancestor in
            guard let block = ancestor.as(IfConfigDeclSyntax.self) else { return false }
            return block.clauses.contains { clause in
                clause.condition?.tokens(viewMode: .sourceAccurate).contains { excluded.contains($0.text) } == true
            }
        }) else { return nil }
        self.role = role
        self.name = name
        self.expression = expression
        self.inheritance = inheritance
    }

    private static func containingType(of member: Syntax) -> Syntax? {
        var current = member
        while let list = current.parent?.as(MemberBlockItemSyntax.self)?.parent,
              let parent = list.parent {
            if parent.is(MemberBlockSyntax.self) {
                return parent.parent
            }
            guard let clause = parent.as(IfConfigClauseSyntax.self),
                  let directive = clause.parent?.parent?.as(IfConfigDeclSyntax.self) else { return nil }
            current = Syntax(directive)
        }
        return nil
    }

    private static func result(in items: CodeBlockItemListSyntax) -> ExprSyntax? {
        guard let last = items.last, items.dropLast().allSatisfy({
            $0.item.is(VariableDeclSyntax.self) || $0.item.is(GuardStmtSyntax.self)
        }) else { return nil }
        return last.item.as(ReturnStmtSyntax.self)?.expression ?? last.item.as(ExprSyntax.self)
    }

    func matches(
        symbols: FoundationFileSymbols, constants: FileLocalConstants, types: SourceKitExpressionTypes, bytes: [UInt8]
    ) -> Bool {
        guard types[expression] == "Foundation.URL" || types[expression] == "Swift.Optional<Foundation.URL>",
              isApp(path: symbols.path, arguments: symbols.arguments),
              AppStoragePath(symbols: symbols, constants: constants).components(of: expression) == role.path
        else { return false }
        return verifies(symbols: symbols, bytes: bytes)
    }

    private func isApp(path: URL, arguments: [String]) -> Bool {
        inheritance.inheritedTypes.contains { item in
            guard let name = item.type.lastToken(viewMode: .sourceAccurate) else { return false }
            let modules: Set<String>
            switch name.text {
            case "App": modules = ["SwiftUI", "SwiftUICore"]
            case "UIApplicationDelegate": modules = ["UIKit", "UIKit.UIApplication"]
            case "NSApplicationDelegate": modules = ["AppKit", "AppKit.NSApplication"]
            default: return false
            }
            return name.refersToSystemSymbol(
                named: name.text, inModules: modules, in: path, compilerArguments: arguments
            )
        }
    }

    private func verifies(symbols: FoundationFileSymbols, bytes: [UInt8]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let query = "Foundation.FileManager.default.urls(for: .\(role.rawValue), in: .userDomainMask).first"
        guard end <= bytes.count,
              let syntax = Parser.parse(source: query).statements.onlyElement?.item.as(MemberAccessExprSyntax.self)
        else { return false }
        let projected = syntax.detached.with(\.leadingTrivia, .spaces(start + 1))
        guard let call = projected.base?.as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              let key = call.arguments.first?.expression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              let domain = call.arguments.last?.expression.as(MemberAccessExprSyntax.self)?.declName.baseName
        else { return false }
        var preview = bytes
        let witness = "(\(query) ?? \(expression.trimmedDescription))"
        preview.replaceSubrange(start..<end, with: witness.utf8)
        guard let text = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(
            text, replacing: symbols.path, compilerArguments: symbols.arguments
        ) { path, args in
            let files = FoundationFileSymbols(path: path, arguments: args)
            let types = SourceKitExpressionTypes(file: path, compilerArguments: args)
            guard types[projected] == "Swift.Optional<Foundation.URL>",
                  files.isFoundation(method, owner: .manager, matching: { $0 == "urls(for:in:)" }) else { return false }
            return [key, domain].allSatisfy { token in
                token.refersToSystemSymbol(
                    named: token.text, inModules: ["Foundation.NSPathUtilities"], in: path, compilerArguments: args
                )
            }
        }
    }
}
