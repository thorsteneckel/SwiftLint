import Foundation
import SwiftLintCore
import SwiftSyntax

struct UnusedURLResourceKeyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unused_url_resource_key",
        name: "Unused URL Resource Key",
        description: "Request only resource keys used by this single-property lookup on a fresh file URL",
        rationale: """
            When a resource lookup on a new file URL immediately projects one property, other requested keys can add
            filesystem work. The analyzer checks a fixed set of Foundation key/property pairs and excludes shared URLs:
            prefetching metadata can affect later cached reads. Review provider-specific error behavior before changing
            a set of keys. POSIX queries made for descriptor identity or other stat fields have separate semantics.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func size(_ shared: URL) throws -> Int? {
                try shared.resourceValues(forKeys: [.fileSizeKey, .nameKey]).fileSize
            }
            """,
            """
            import Foundation
            func size() throws -> Int? {
                try URL(fileURLWithPath: "/tmp/example").resourceValues(forKeys: [.fileSizeKey]).fileSize
            }
            """,
            """
            import Foundation
            func metadata() throws -> URLResourceValues {
                try URL(fileURLWithPath: "/tmp/example").resourceValues(forKeys: [.creationDateKey, .nameKey])
            }
            """,
            """
            import Foundation
            func prefetch() throws -> Int? {
                let file = URL(fileURLWithPath: "/tmp/example")
                let size = try file.resourceValues(forKeys: [.fileSizeKey, .nameKey]).fileSize
                print(try file.resourceValues(forKeys: [.nameKey]).name as Any)
                return size
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func size(_ path: String) throws -> Int? {
                let file = URL(fileURLWithPath: path)
                return try file.resourceValues(forKeys: [.fileSizeKey, .↓nameKey]).fileSize
            }
            """,
            """
            import Foundation
            func modified() throws -> Date? {
                let file = URL(fileURLWithPath: "/tmp/example")
                let values = try file.resourceValues(forKeys: [.↓isDirectoryKey, .contentModificationDateKey])
                return values.contentModificationDate
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        return visitor.sites.flatMap { site in
            site.unusedKeys(with: symbols, constants: visitor.constants).map { token in
                let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var sites = [Site]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct Site {
    let receiver: ExprSyntax
    let queryItem: CodeBlockItemSyntax
    let method: TokenSyntax
    let property: TokenSyntax
    let keys: [Key]
    let boundResult: (use: TokenSyntax, initializer: SyntaxIdentifier)?

    private static let properties: Set<String> = [
        "attributeModificationDate",
        "contentModificationDate",
        "creationDate",
        "fileSize",
        "isDirectory",
        "isHidden",
        "isRegularFile",
        "isSymbolicLink",
        "name",
    ]

    init?(_ node: MemberAccessExprSyntax) {
        let property = node.declName.baseName
        guard Self.properties.contains(property.text), let base = node.base,
              let item = node.closestItem else { return nil }
        let query: FunctionCallExprSyntax
        if let direct = base.as(FunctionCallExprSyntax.self) {
            query = direct
            queryItem = item
            boundResult = nil
        } else {
            guard let local = base.as(DeclReferenceExprSyntax.self)?.baseName,
                  let binding = item.precedingUnsharedConstant(named: local),
                  let operation = binding.value.as(TryExprSyntax.self), operation.questionOrExclamationMark == nil,
                  let call = operation.expression.as(FunctionCallExprSyntax.self) else { return nil }
            query = call
            queryItem = binding.item
            boundResult = (local, binding.value.id)
        }
        guard let member = query.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "resourceValues", let receiver = member.base,
              let argument = query.arguments.onlyElement, argument.label?.text == "forKeys",
              let elements = argument.expression.as(ArrayExprSyntax.self)?.elements, elements.count > 1
        else { return nil }
        let keys = elements.compactMap { Key($0.expression) }
        let names = Set(keys.map(\.token.text))
        guard keys.count == elements.count, names.count == keys.count, names.contains(property.text + "Key"),
              names.allSatisfy({ Self.properties.contains(String($0.dropLast(3))) }) else { return nil }
        self.receiver = receiver
        method = member.declName.baseName
        self.property = property
        self.keys = keys
    }

    func unusedKeys(with symbols: FoundationFileSymbols, constants: FileLocalConstants) -> [TokenSyntax] {
        if let boundResult {
            let binding = constants.initializer(for: boundResult.use, in: symbols.path, arguments: symbols.arguments)
            guard binding?.expression.id == boundResult.initializer else { return [] }
        }
        guard symbols.isFoundation(method, owner: .url, matching: { $0 == "resourceValues(forKeys:)" }),
              hasUnsharedURL(with: symbols, constants: constants),
              property.refersToSystemSymbol(named: property.text, inModules: ["Foundation", "FoundationEssentials"],
                                            in: symbols.path, compilerArguments: symbols.arguments),
              keys.allSatisfy({ $0.isFoundation(in: symbols) }) else { return [] }
        return keys.map(\.token).filter { $0.text != property.text + "Key" }
    }

    private func hasUnsharedURL(with symbols: FoundationFileSymbols, constants: FileLocalConstants) -> Bool {
        if symbols.isFreshFileURL(receiver, before: queryItem, constants: constants) {
            return true
        }
        let source: ExprSyntax
        if let local = receiver.as(DeclReferenceExprSyntax.self)?.baseName {
            guard let binding = queryItem.precedingUnsharedConstant(named: local),
                  let origin = constants.initializer(for: local, in: symbols.path, arguments: symbols.arguments),
                  origin.expression.id == binding.value.id else { return false }
            source = binding.value
        } else {
            source = receiver
        }
        // Both key sets query the same new URL. No conversion to a POSIX pathname is involved.
        guard let call = source.as(FunctionCallExprSyntax.self), let label = call.arguments.onlyElement?.label,
              label.text == "fileURLWithPath" else { return false }
        return symbols.isFoundation(label, owner: .url) { $0 == "init(fileURLWithPath:)" }
    }
}

private struct Key {
    let token: TokenSyntax
    let qualifier: TokenSyntax?

    init?(_ expression: ExprSyntax) {
        guard let member = expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text.hasSuffix("Key")
        else { return nil }
        token = member.declName.baseName
        if let base = member.base {
            let name: TokenSyntax?
            if let type = base.as(MemberAccessExprSyntax.self),
               type.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Foundation" {
                name = type.declName.baseName
            } else {
                name = base.as(DeclReferenceExprSyntax.self)?.baseName
            }
            guard let name, name.text == "URLResourceKey" else { return nil }
            qualifier = name
        } else {
            qualifier = nil
        }
    }

    func isFoundation(in symbols: FoundationFileSymbols) -> Bool {
        let modules: Set<String> = ["Foundation", "Foundation.NSURL", "FoundationEssentials"]
        return [token, qualifier].compactMap(\.self).allSatisfy {
            $0.refersToSystemSymbol(named: $0.text, inModules: modules, in: symbols.path,
                                    compilerArguments: symbols.arguments)
        }
    }
}

private extension SyntaxProtocol {
    var closestItem: CodeBlockItemSyntax? {
        var ancestor = parent
        while let node = ancestor {
            if let item = node.as(CodeBlockItemSyntax.self) {
                return item
            }
            ancestor = node.parent
        }
        return nil
    }
}
