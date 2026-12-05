import Foundation
import SwiftLintCore
import SwiftSyntax

struct UnclosedLocalFileHandleRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unclosed_local_file_handle",
        name: "Unclosed Local File Handle",
        description: "Close a locally opened FileHandle on every exit that retains ownership",
        rationale: """
            A return or thrown error can bypass a close at the end of a scope. Explicit cleanup also
            makes close errors observable while the caller can still handle them. A defer can suit a
            read-only handle. For writes, arrange to propagate or handle a close error explicitly.

            The analyzer follows local immutable bindings, branches and simple aliases of opened files.
            Passing the handle or its descriptor to another owner is an ownership boundary. Standard
            streams, borrowed descriptors and application-specific cleanup protocols have their own contracts.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func open(_ url: URL) throws -> FileHandle { try FileHandle(forReadingFrom: url) }
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func inspect(_ url: URL) throws {
                let ↓handle = try FileHandle(forReadingFrom: url)
                _ = try handle.readToEnd()
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.openings.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.openings.compactMap { opening in
            guard let label = opening.call.arguments.onlyElement?.label,
                  let symbol = ResolvedSymbolPath(at: label, in: path, compilerArguments: compilerArguments,
                                                  requiringSystem: true),
                  symbol.components == ["Foundation", "FileHandle", "init(" + label.text + ":)"] else { return nil }
            let names = visitor.aliases(of: opening.name.text)
            let paths = FileHandleCleanupPaths(path: path, arguments: compilerArguments, constants: visitor.constants,
                                               types: types, opening: opening.call, names: names)
            guard paths.leavesHandleOpen(opening.items) else { return nil }
            let location = Location(file: file, position: opening.name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private struct Opening {
        let name: TokenSyntax
        let call: FunctionCallExprSyntax
        let items: [CodeBlockItemSyntax]

        private static let labels: Set<String> = [
            "forReadingFrom",
            "forWritingTo",
            "forUpdating",
            "forReadingAtPath",
            "forWritingAtPath",
            "forUpdatingAtPath",
        ]

        init?(name: TokenSyntax, value: ExprSyntax?, items: [CodeBlockItemSyntax]?) {
            guard let items, let value else { return nil }
            let expression = value.as(TryExprSyntax.self)?.expression ?? value
            guard let call = expression.as(FunctionCallExprSyntax.self), let label = call.arguments.onlyElement?.label,
                  Self.labels.contains(label.text) else { return nil }
            self.name = name
            self.call = call
            self.items = items
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var openings = [Opening]()
        private var aliasesByName = [String: Set<String>]()

        func aliases(of name: String) -> Set<String> {
            var names: Set<String> = [name]
            var pending = [name]
            while let next = pending.popLast() {
                for alias in aliasesByName[next] ?? [] where names.insert(alias).inserted {
                    pending.append(alias)
                }
            }
            return names
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
            guard node.bindingSpecifier.tokenKind == .keyword(.let), node.attributes.isEmpty,
                  let binding = node.bindings.onlyElement,
                  let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let value = binding.initializer?.value else { return }
            if let reference = value.as(DeclReferenceExprSyntax.self) {
                aliasesByName[reference.baseName.text, default: []].insert(name.text)
            }
            if let opening = Opening(name: name, value: value, items: following(node.parent)) {
                openings.append(opening)
            }
        }

        override func visitPost(_ node: OptionalBindingConditionSyntax) {
            constants.record(node)
            guard node.bindingSpecifier.tokenKind == .keyword(.let),
                  let name = node.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let conditions = node.parent?.parent?.as(ConditionElementListSyntax.self), conditions.count == 1
            else { return }
            let items: [CodeBlockItemSyntax]?
            if let conditional = conditions.parent?.as(IfExprSyntax.self) {
                items = Array(conditional.body.statements)
            } else if let statement = conditions.parent?.as(GuardStmtSyntax.self) {
                items = following(statement.parent)
            } else {
                return
            }
            if let opening = Opening(name: name, value: node.initializer?.value, items: items) {
                openings.append(opening)
            }
        }

        private func following(_ node: Syntax?) -> [CodeBlockItemSyntax]? {
            guard let item = node?.as(CodeBlockItemSyntax.self),
                  let list = item.parent?.as(CodeBlockItemListSyntax.self),
                  list.parent?.is(CodeBlockSyntax.self) == true, let index = list.index(of: item) else { return nil }
            return Array(list[list.index(after: index)...])
        }
    }
}
