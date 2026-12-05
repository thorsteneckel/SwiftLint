import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MutableModuleVariableRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "mutable_module_variable",
        name: "Mutable Module Variable",
        description: "Review stored mutable variables declared at file scope",
        rationale: """
            This optional architecture policy reports names in syntactically stored `var` bindings at file scope,
            including observed variables and declarations inside conditional-compilation branches. It does not
            report `let` declarations, computed properties, type members or local variables. All source branches
            are checked regardless of their compilation conditions. Attributes and unexpanded macros can change
            a declaration's meaning, and the rule does not resolve them or check mutation of reference values.
            Actor isolation and external synchronization can make a global variable appropriate; a finding is
            not a concurrency-safety diagnosis. No automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let shared = 1",
            "var value: Int { get { 1 } set {} }",
            "var value: Int { 1 }",
            "struct State { static var shared = 1; var value = 2 }",
            "func f() { var local = 1; local += 1 }",
            "if true { var local = 1; local += 1 }",
            "let closure = { var local = 1; return local }",
            "#if DEBUG\nstruct S { static var value = 1 }\n#endif",
        ]),
        triggeringExamples: #examples([
            "var ↓shared = 1",
            "private var ↓first = 1, ↓second = 2",
            "var (↓first, ↓second) = (1, 2)",
            "var ↓observed = 0 { willSet {} didSet {} }",
            "@MainActor var ↓isolated = 0",
            "#if DEBUG\nvar ↓debug = true\n#else\nvar ↓release = true\n#endif",
        ])
    )
}

private extension MutableModuleVariableRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.bindingSpecifier.tokenKind == .keyword(.var),
                  node.bindingSpecifier.presence == .present,
                  isFileScope(node) else { return }
            for binding in node.bindings where !binding.hasError && isStored(binding) {
                violations.append(contentsOf: identifiers(in: binding.pattern))
            }
        }

        private func isFileScope(_ node: VariableDeclSyntax) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                switch current.kind {
                case .sourceFile:
                    return true
                case .codeBlockItem, .codeBlockItemList, .ifConfigClause, .ifConfigClauseList, .ifConfigDecl:
                    ancestor = current.parent
                default:
                    return false
                }
            }
            return false
        }

        private func isStored(_ binding: PatternBindingSyntax) -> Bool {
            guard let block = binding.accessorBlock else { return true }
            guard case let .accessors(accessors) = block.accessors, !accessors.isEmpty else { return false }
            return accessors.allSatisfy {
                !$0.hasError && ($0.accessorSpecifier.text == "willSet" || $0.accessorSpecifier.text == "didSet")
            }
        }

        private func identifiers(in pattern: PatternSyntax) -> [AbsolutePosition] {
            if let identifier = pattern.as(IdentifierPatternSyntax.self)?.identifier,
               identifier.presence == .present {
                return [identifier.positionAfterSkippingLeadingTrivia]
            }
            if let tuple = pattern.as(TuplePatternSyntax.self) {
                return tuple.elements.flatMap { identifiers(in: $0.pattern) }
            }
            return []
        }
    }
}
