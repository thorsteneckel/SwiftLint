import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct ReadUnusedPrefixedVariableRule: AnalyzerRule {
    var configuration = ReadUnusedPrefixedVariableConfiguration()

    static let description = RuleDescription(
        identifier: "read_unused_prefixed_variable",
        name: "Read Unused-Prefixed Variable",
        description: "Rename a local binding whose value is read despite its unused prefix",
        rationale: """
            A prefix reserved for unused values is misleading when the value is consumed. Choose a descriptive
            name for the value, or use the wildcard pattern when discarding it. The analyzer resolves references
            to written local declarations, including shadowed names. For mutable bindings it checks explicit value
            contexts such as returns and ordinary call arguments. Projects can configure their own prefixes.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ _required: Int) { print(_required) }",
            "func f() { var _ignored = 0; _ignored = 1 }",
            "func f() { let _ignored = 1; _ = _ignored }",
        ]),
        triggeringExamples: #examples([
            "func f() -> Int { let ↓_result = 2; return _result }",
            "func f() { var ↓_item = 3; _item = 4; print(_item) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let prefixes = configuration.unusedPrefixes.filter(\.isNotEmpty)
        guard prefixes.isNotEmpty else { return [] }
        let visitor = Visitor(prefixes: prefixes)
        visitor.walk(file.syntaxTree)
        guard visitor.immutableBindings.isNotEmpty else { return [] }
        var reported = Set<Int>()
        for reference in visitor.references {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(reference.name.positionAfterSkippingLeadingTrivia),
                arguments: compilerArguments
            )
            guard let symbol = try? request.sendIfNotDisabled(),
                  symbol["key.kind"] as? String == "source.lang.swift.ref.var.local",
                  path.matchesSourceKitFilePath(symbol["key.filepath"] as? String),
                  let offset = symbol["key.offset"] as? Int64,
                  let immutable = visitor.immutableBindings[Int(offset)],
                  immutable || reference.isExplicitRead else { continue }
            reported.insert(Int(offset))
        }
        return reported.sorted().map { offset in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severityConfiguration.severity,
                           location: Location(file: file, position: AbsolutePosition(utf8Offset: offset)))
        }
    }
}

private extension ReadUnusedPrefixedVariableRule {
    struct Reference {
        let name: TokenSyntax
        let isExplicitRead: Bool
    }

    final class Visitor: SyntaxVisitor {
        let prefixes: [String]
        var immutableBindings = [Int: Bool]()
        var references = [Reference]()

        init(prefixes: [String]) {
            self.prefixes = prefixes
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: VariableDeclSyntax) {
            guard node.attributes.isEmpty, node.modifiers.isEmpty else { return }
            for binding in node.bindings where binding.accessorBlock == nil {
                guard let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      hasUnusedPrefix(name) else { continue }
                let initializedLet = node.bindingSpecifier.tokenKind == .keyword(.let) && binding.initializer != nil
                immutableBindings[name.positionAfterSkippingLeadingTrivia.utf8Offset] = initializedLet
            }
        }

        override func visitPost(_ node: DeclReferenceExprSyntax) {
            guard hasUnusedPrefix(node.baseName) else { return }
            var value = ExprSyntax(node)
            while let element = value.parent?.as(LabeledExprSyntax.self),
                  let tuple = element.parent?.parent?.as(TupleExprSyntax.self),
                  tuple.elements.count == 1, element.label == nil, element.trailingComma == nil {
                value = ExprSyntax(tuple)
            }
            if let expressions = value.parent?.as(ExprListSyntax.self), expressions.count == 3,
               expressions.dropFirst().first?.is(AssignmentExprSyntax.self) == true {
                guard expressions.last?.id == value.id,
                      expressions.first?.is(DiscardAssignmentExprSyntax.self) == false else { return }
                references.append(Reference(name: node.baseName, isExplicitRead: true))
                return
            }
            guard let parent = value.parent, !parent.is(InOutExprSyntax.self) else { return }
            let argument = parent.as(LabeledExprSyntax.self)?.parent?.parent
            let explicit = parent.is(ReturnStmtSyntax.self) || parent.is(InitializerClauseSyntax.self) ||
                parent.is(ConditionElementSyntax.self) || parent.is(SwitchExprSyntax.self) ||
                parent.is(ArrayElementSyntax.self) || parent.is(DictionaryElementSyntax.self) ||
                argument?.is(FunctionCallExprSyntax.self) == true || argument?.is(ExpressionSegmentSyntax.self) == true
            references.append(Reference(name: node.baseName, isExplicitRead: explicit))
        }

        private func hasUnusedPrefix(_ token: TokenSyntax) -> Bool {
            let name = token.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
            return name != "_" && prefixes.contains { name.utf8.starts(with: $0.utf8) }
        }
    }
}
