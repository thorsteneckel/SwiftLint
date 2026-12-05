import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct RequiredImportsRule: Rule {
    var configuration = RequiredImportsConfiguration()

    static let description = RuleDescription(
        identifier: "required_imports",
        name: "Required Imports",
        description: "Nonempty source files should explicitly import each configured module",
        rationale: """
            Configure `modules` in the lint configuration for the target or directory where the convention
            applies. The default list is empty. A scoped import, a re-export or an import guarded by
            conditional compilation records an explicit dependency on its root module. No import is added
            automatically. Use a separate import-order rule to control where imports appear.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "struct App {}",
            "// Generated file".asExample(configuration: ["modules": ["Foundation"]]),
            "import struct Foundation.URL\nstruct Document {}".asExample(configuration: ["modules": ["Foundation"]]),
            "#if canImport(UIKit)\nimport UIKit\n#endif".asExample(configuration: ["modules": ["UIKit"]]),
        ]),
        triggeringExamples: #examples([
            "↓struct App {}".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import FoundationXML\nstruct Document {}".asExample(configuration: ["modules": ["Foundation"]]),
        ]).skipWrappingInStringTests()
    )
}

private extension RequiredImportsRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            guard !configuration.modules.isEmpty, !node.hasError,
                  let first = node.statements.first else { return .skipChildren }
            var missing = configuration.modules.reduce(into: [[UInt8]: String]()) { names, module in
                names[Array(module.utf8)] = module
            }
            recordImports(in: node.statements, missing: &missing)
            if !missing.isEmpty {
                let names = missing.values.sorted().joined(separator: ", ")
                violations.append(.init(
                    position: first.positionAfterSkippingLeadingTrivia,
                    reason: "Missing required imports: " + names + " (configured)"
                ))
            }
            return .skipChildren
        }

        private func recordImports(in statements: CodeBlockItemListSyntax, missing: inout [[UInt8]: String]) {
            for statement in statements {
                if let declaration = statement.item.as(ImportDeclSyntax.self),
                   let root = declaration.path.first, let name = Identifier(root.name)?.name {
                    missing.removeValue(forKey: Array(name.utf8))
                } else if let conditional = statement.item.as(IfConfigDeclSyntax.self) {
                    for clause in conditional.clauses {
                        if case let .statements(items) = clause.elements {
                            recordImports(in: items, missing: &missing)
                        }
                    }
                }
            }
        }
    }
}
