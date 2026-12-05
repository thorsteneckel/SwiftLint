import Foundation
import SwiftLintCore
import SwiftSyntax

struct DirectoryEnumeratorEmptinessRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "directory_enumerator_emptiness",
        name: "Directory Enumerator Emptiness",
        description: "Read the first directory entry to test whether a fresh enumerator is empty",
        rationale: """
            allObjects exhausts a directory enumerator and retains every result, even if only its emptiness matters.
            Use nextObject() on the same enumerator with its existing URL, filters and traversal options.
            Preserve the original handling of a missing enumerator. For a Bool? result, an optional map can keep nil:
            enumerator.map { $0.nextObject() == nil }. An explicit error handler can observe later entries, and a
            reused enumerator exposes its position, so neither is covered by this rule.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func empty(_ url: URL) throws -> Bool {
                try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: []).isEmpty
            }
            """,
            """
            import Foundation
            func empty(_ path: String) -> Bool? {
                FileManager.default.enumerator(atPath: path).map { $0.nextObject() == nil }
            }
            """,
            """
            import Foundation
            func consume(_ it: FileManager.DirectoryEnumerator) -> Bool { it.allObjects.isEmpty }
            """,
            """
            import Foundation
            func empty(_ url: URL) -> Bool? {
                let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: []) { _, error in
                    print(error)
                    return true
                }
                return entries?.allObjects.isEmpty
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func empty(_ path: String) -> Bool? {
                FileManager.default.enumerator(atPath: path)?.↓allObjects.isEmpty
            }
            """,
            """
            import Foundation
            func empty(_ url: URL) -> Bool {
                guard let entries = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [],
                                                                   options: [.skipsHiddenFiles]) else { return false }
                return entries.↓allObjects.isEmpty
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
        return visitor.sites.compactMap { site in
            guard site.resolves(in: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: site.allObjects.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: MemberAccessExprSyntax) {
            if let site = Site(node) {
                sites.append(site)
            }
        }
    }
}

private struct Site {
    let type: TokenSyntax
    let singleton: TokenSyntax
    let method: TokenSyntax
    let signature: String
    let allObjects: TokenSyntax
    let empty: TokenSyntax

    init?(_ node: MemberAccessExprSyntax) {
        guard node.declName.baseName.text == "isEmpty",
              let array = node.base?.as(MemberAccessExprSyntax.self), array.declName.baseName.text == "allObjects",
              let base = array.base else { return nil }
        let factory: FunctionCallExprSyntax?
        if let optional = base.as(OptionalChainingExprSyntax.self) {
            factory = optional.expression.as(FunctionCallExprSyntax.self)
        } else if let forced = base.as(ForceUnwrapExprSyntax.self) {
            factory = forced.expression.as(FunctionCallExprSyntax.self)
        } else {
            factory = unsharedEnumerator(base, result: node)
        }
        guard let factory, factory.trailingClosure == nil, factory.additionalTrailingClosures.isEmpty,
              let function = factory.calledExpression.as(MemberAccessExprSyntax.self),
              function.declName.baseName.text == "enumerator",
              let shared = function.base?.as(MemberAccessExprSyntax.self),
              shared.declName.baseName.text == "default", let name = shared.base?.finalName, name.text == "FileManager"
        else { return nil }
        let labels = factory.arguments.map { $0.label?.text }
        if labels == ["atPath"] {
            signature = "enumerator(atPath:)"
        } else {
            guard labels.prefix(2).elementsEqual(["at", "includingPropertiesForKeys"]),
                  labels.dropFirst(2).allSatisfy({ $0 == "options" || $0 == "errorHandler" }),
                  factory.arguments.first(where: { $0.label?.text == "errorHandler" })
                      .map({ $0.expression.is(NilLiteralExprSyntax.self) }) ?? true else { return nil }
            signature = "enumerator(at:includingPropertiesForKeys:options:errorHandler:)"
        }
        type = name
        singleton = shared.declName.baseName
        method = function.declName.baseName
        allObjects = array.declName.baseName
        empty = node.declName.baseName
    }

    func resolves(in path: URL, arguments: [String]) -> Bool {
        let foundation: Set<String> = ["Foundation", "FoundationEssentials", "Foundation.NSFileManager"]
        let references = [
            (type, "FileManager", foundation),
            (singleton, "default", foundation),
            (method, signature, foundation),
            (allObjects, "allObjects", ["Foundation", "Foundation.NSEnumerator"]),
            (empty, "isEmpty", ["Swift"]),
        ]
        return references.allSatisfy { token, symbol, modules in
            token.refersToSystemSymbol(named: symbol, inModules: modules, in: path, compilerArguments: arguments)
        }
    }
}

private func unsharedEnumerator(_ base: ExprSyntax, result: MemberAccessExprSyntax) -> FunctionCallExprSyntax? {
    guard let local = base.as(DeclReferenceExprSyntax.self)?.baseName.text,
          let returned = result.parent?.as(ReturnStmtSyntax.self),
          let item = returned.parent?.as(CodeBlockItemSyntax.self),
          let items = item.parent?.as(CodeBlockItemListSyntax.self),
          items.count == 2, items.last?.id == item.id, items.parent?.parent?.is(FunctionDeclSyntax.self) == true,
          let check = items.first?.item.as(GuardStmtSyntax.self),
          let binding = check.conditions.onlyElement?.condition.as(OptionalBindingConditionSyntax.self),
          binding.bindingSpecifier.text == "let",
          binding.pattern.as(IdentifierPatternSyntax.self)?.identifier.text == local
    else { return nil }
    return binding.initializer?.value.as(FunctionCallExprSyntax.self)
}

private extension ExprSyntax {
    var finalName: TokenSyntax? {
        `as`(DeclReferenceExprSyntax.self)?.baseName ?? `as`(MemberAccessExprSyntax.self)?.declName.baseName
    }
}
