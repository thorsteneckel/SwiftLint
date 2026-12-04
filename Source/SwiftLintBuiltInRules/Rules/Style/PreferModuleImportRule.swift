import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct PreferModuleImportRule: Rule {
    var configuration = PreferModuleImportConfiguration()

    static let description = RuleDescription(
        identifier: "prefer_module_import",
        name: "Prefer Module Import",
        description: "Review selective imports from configured top-level modules",
        rationale: """
            This optional project style reports imports with an explicit declaration kind, such as
            `import struct Foundation.Date`, when the first written path component is in `modules`. The list
            is empty by default. Ordinary imports, including dotted imports without a declaration kind, are not
            checked. A configured name is matched against the complete first component, not a prefix; enclosing
            backticks are ignored and the remaining UTF-8 spelling is compared exactly.

            This syntax-only check does not resolve module aliases, distinguish submodules from nested symbols,
            or infer the active target. It checks all syntactically present conditional-compilation branches and
            applies equally to attributed or access-modified imports. Imports containing syntax errors are
            skipped. A selective import may deliberately limit visibility or avoid a name collision, so this
            advisory offers no automatic replacement. Use file exclusions or disable commands for exceptions.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "import struct Foundation.Date",
            "import Foundation".asExample(configuration: ["modules": ["Foundation"]]),
            "import Foundation.NSDate".asExample(configuration: ["modules": ["Foundation"]]),
            "import struct FoundationExtra.Date".asExample(configuration: ["modules": ["Foundation"]]),
            "import struct Other.Date".asExample(configuration: ["modules": ["Foundation"]]),
            "import struct `class`.Item".asExample(configuration: ["modules": ["Other"]]),
            "import struct Foundation".asExample(configuration: ["modules": ["Foundation"]],
                                                  excludeFromDocumentation: true),
            "import func Foundation.".asExample(configuration: ["modules": ["Foundation"]],
                                                 excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "↓import struct Foundation.Date".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import class Foundation.NSObject".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import func Foundation.NSLog".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import var Foundation.value".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import typealias Foundation.Value".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import protocol Foundation.Value".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import enum Foundation.Value".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import struct Foundation.Sub.Value".asExample(configuration: ["modules": ["Foundation"]]),
            "@testable ↓import struct Foundation.Date".asExample(configuration: ["modules": ["Foundation"]]),
            "public ↓import struct Foundation.Date".asExample(configuration: ["modules": ["Foundation"]]),
            "↓import struct `class`.Item".asExample(configuration: ["modules": ["class"]]),
            "↓import struct Foundation.Date".asExample(configuration: ["modules": ["`Foundation`"]]),
            "#if DEBUG\n↓import struct Foundation.Date\n#else\n↓import func Foundation.NSLog\n#endif"
                .asExample(configuration: ["modules": ["Foundation"]]),
            "let emoji = \"😀\"\n↓import struct Foundation.Date"
                .asExample(configuration: ["modules": ["Foundation"]], testWrappingInString: false),
        ])
    )
}

private extension PreferModuleImportRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ImportDeclSyntax) {
            guard !node.hasError, node.importKeyword.presence == .present,
                  let kind = node.importKindSpecifier, kind.presence == .present,
                  node.path.count >= 2, let first = node.path.first?.name, first.presence == .present,
                  node.path.allSatisfy({ $0.name.presence == .present }) else { return }
            let module = normalized(first.text)
            guard configuration.modules.contains(where: { normalized($0).utf8.elementsEqual(module.utf8) }) else {
                return
            }
            violations.append(node.importKeyword.positionAfterSkippingLeadingTrivia)
        }

        private func normalized(_ name: String) -> String {
            if name.count >= 2, name.first == "`", name.last == "`" {
                return String(name.dropFirst().dropLast())
            }
            return name
        }
    }
}
