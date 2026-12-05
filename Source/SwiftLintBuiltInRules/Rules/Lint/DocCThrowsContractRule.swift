import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCThrowsContractRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_throws_contract",
        name: "DocC Throws Contract",
        description: "Document whether a Swift API can throw in its attached DocC Throws field",
        rationale: """
            Functions, initializers, and computed property or subscript getters expose their throwing behavior in
            their signatures, including protocol requirements. An attached documentation comment should describe
            when a throwing or rethrowing API throws. A nonthrowing API, including one declared with Swift.Never
            as its error, should omit the Throws field. Undocumented declarations can inherit their documentation.

            When a typed Throws field explicitly names a different concrete error type in backticks, the rule
            can check the claim, including a named enum case, if both types are distinct error structs or enums declared
            in the same file. Plain prose, aliases, externally defined types, and lists of possible errors require
            additional context. The rule does not enumerate errors from a function body.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "/// Refreshes the cache.\nfunc refresh() {}",
            "/// - Throws: When the input is invalid.\nfunc parse() throws {}",
            "func parse() throws {}",
            "/// Returns zero.\nfunc zero() throws(Swift.Never) -> Int { 0 }",
            "/// - Throws: Any closure error.\nfunc run(_ f: () throws -> Void) rethrows {}",
        ]),
        triggeringExamples: #examples([
            "/// - Throws: An input error.\n↓func reset() {}",
            "/// Loads a record.\nfunc load() ↓throws {}",
            "protocol Store {\n    /// A record.\n    var record: Int { get ↓throws }\n}",
        ])
    )
}

private extension DocCThrowsContractRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var names: ErrorTypeNames = {
            let names = ErrorTypeNames(viewMode: .sourceAccurate)
            names.walk(file.syntaxTree)
            return names
        }()

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            check(node, throwsClause: node.signature.effectSpecifiers?.throwsClause)
            return .skipChildren
        }

        override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
            check(node, throwsClause: node.signature.effectSpecifiers?.throwsClause)
            return .skipChildren
        }

        override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
            if let binding = node.bindings.onlyElement, let block = binding.accessorBlock {
                check(node, throwsClause: block.getAccessor?.effectSpecifiers?.throwsClause)
            }
            return .skipChildren
        }

        override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
            if let block = node.accessorBlock {
                check(node, throwsClause: block.getAccessor?.effectSpecifiers?.throwsClause)
            }
            return .skipChildren
        }

        override func visit(_: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

        private func check(_ node: some SyntaxProtocol, throwsClause: ThrowsClauseSyntax?) {
            guard !node.hasError, let docs = ThrowsDocumentation(trivia: node.leadingTrivia) else { return }
            let type = throwsClause?.type?.trimmedDescription
            let neverThrows = type == "Swift.Never" || (type == "Never" && !names.declared.contains("Never"))
            let position = (throwsClause?.throwsSpecifier.positionAfterSkippingLeadingTrivia)
                ?? node.positionAfterSkippingLeadingTrivia
            let reason: String
            if throwsClause == nil || neverThrows {
                guard docs.field != nil else { return }
                reason = "Remove the Throws field from this nonthrowing declaration"
            } else if docs.field?.isEmpty != false {
                reason = "Describe when this declaration throws in a Throws field"
            } else if let type, let documented = docs.explicitErrorName, names.isUnambiguousError(type),
                      let other = names.errorType(for: documented), other != type {
                reason = "The Throws field names '\(documented)', but the declared error type is '\(type)'"
            } else {
                return
            }
            violations.append(ReasonedRuleViolation(position: position, reason: reason))
        }
    }
}

private final class ErrorTypeNames: SyntaxAnyVisitor {
    var declared: Set<String> = []
    private var ambiguous: Set<String> = []
    private var errors: Set<String> = []

    private var casesByType = [String: Set<String>]()

    func errorType(for symbol: String) -> String? {
        if isUnambiguousError(symbol) {
            return symbol
        }
        let parts = symbol.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let type = String(parts[0])
        return isUnambiguousError(type) && casesByType[type]?.contains(String(parts[1])) == true ? type : nil
    }

    func isUnambiguousError(_ name: String) -> Bool {
        errors.contains(name) && !ambiguous.contains(name)
    }

    override func visitAny(_ node: Syntax) -> SyntaxVisitorContinueKind {
        if let group = node.asProtocol((any DeclGroupSyntax).self),
           let name = node.asProtocol((any NamedDeclSyntax).self)?.name.text {
            record(name)
            if node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true,
               node.is(EnumDeclSyntax.self) || node.is(StructDeclSyntax.self),
               group.inheritanceClause?.inheritedTypes.contains(where: {
                   ["Error", "Swift.Error"].contains($0.type.trimmedDescription)
               }) == true {
                errors.insert(name)
                if let declaration = node.as(EnumDeclSyntax.self) {
                    casesByType[name] = Set(declaration.memberBlock.members.flatMap { member in
                        member.decl.as(EnumCaseDeclSyntax.self)?.elements.map(\.name.text) ?? []
                    })
                }
            }
        } else if let name = node.as(TypeAliasDeclSyntax.self)?.name.text ??
            node.as(GenericParameterSyntax.self)?.name.text ?? node.as(AssociatedTypeDeclSyntax.self)?.name.text {
            record(name)
        }
        return .visitChildren
    }

    private func record(_ name: String) {
        if !declared.insert(name).inserted {
            ambiguous.insert(name)
        }
    }
}
