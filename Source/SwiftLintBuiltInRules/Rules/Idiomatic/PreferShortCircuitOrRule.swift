import Foundation
import SourceKittenFramework
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct PreferShortCircuitOrRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "prefer_short_circuit_or",
        name: "Prefer Short-Circuit Or",
        description: "Use short-circuit OR for this Boolean fallback",
        rationale: """
            When the true branch of a ternary reads its immutable Boolean condition again, the standard ||
            operator expresses the same choice. Its right operand runs only when the condition is false.
            The analyzer checks both references, all three Boolean operands and the operator selected for
            the proposed expression. It leaves computed properties and effectful or ownership-sensitive
            autoclosure conversions alone.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ b: Bool, _ c: Bool) -> Bool { b ? c : b }",
            "func f(_ b: Bool, _ c: Bool) -> Bool? { b ? b : Optional(c) }",
            "struct Box { var b: Bool { .random() }; func f() -> Bool { b ? b : false } }",
            "func f(_ test: () -> Bool) -> Bool { test() ? test() : false }",
            "func f(_ b: inout Bool) -> Bool { b ? b : false }",
            "func f(_ b: Bool, _ run: () async -> Bool) async -> Bool { b ? b : await run() }",
            """
            func || (lhs: Bool, rhs: Bool) -> Bool { true }
            func f(_ b: Bool, _ run: () -> Bool) -> Bool { b ? b : run() }
            """,
        ]),
        triggeringExamples: #examples([
            "func f(_ b: Bool, _ c: Bool) -> Bool { b ↓? b : c }",
            "func f(_ b: Bool, _ run: () -> Bool) -> Bool { b ↓? b : run() }",
            "func f(_ b: Bool) -> Bool { let value = b; return (value) ↓? value : false }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let candidates = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.candidates)
        guard !candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return candidates.compactMap { ternary in
            guard types[ternary] == "Swift.Bool",
                  [ternary.condition, ternary.thenExpression, ternary.elseExpression].allSatisfy({
                      types[$0] == "Swift.Bool"
                  }), ternary.selectsStandardOr(in: file.contents, path: path, arguments: compilerArguments)
            else { return nil }
            let position = ternary.questionMark.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var candidates = [TernaryExprSyntax]()

        override func visitPost(_ node: TernaryExprSyntax) {
            guard !node.hasError, let condition = node.condition.immutableBinding,
                  node.thenExpression.immutableBinding?.id == condition.id,
                  !node.elseExpression.tokens(viewMode: .sourceAccurate).contains(where: {
                      [.keyword(.try), .keyword(.await), .keyword(.consume), .keyword(.borrow), .pound]
                          .contains($0.tokenKind)
                  }) else { return }
            candidates.append(node)
        }
    }
}

private extension ExprSyntax {
    var immutableBinding: Syntax? {
        if let element = `as`(TupleExprSyntax.self)?.elements.onlyElement, element.label == nil,
           element.trailingComma == nil {
            return element.expression.immutableBinding
        }
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let first = names.first.map({ Syntax($0.syntax) }), first.isImmutableLocal else { return nil }
                return first
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}

private extension Syntax {
    var isImmutableLocal: Bool {
        if let parameter = `as`(FunctionParameterSyntax.self) {
            return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
        }
        if let parameter = `as`(ClosureParameterSyntax.self), let type = parameter.type {
            return parameter.attributes.isEmpty && parameter.modifiers.isEmpty && !type.is(AttributedTypeSyntax.self)
        }
        guard let binding = `as`(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.let), variable.attributes.isEmpty,
              variable.modifiers.isEmpty else { return false }
        return variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent?.is(CodeBlockSyntax.self) == true
    }
}

private extension TernaryExprSyntax {
    func selectsStandardOr(in source: String, path: URL, arguments: [String]) -> Bool {
        let start = positionAfterSkippingLeadingTrivia.utf8Offset
        let end = endPositionBeforeTrailingTrivia.utf8Offset
        let bytes = source.utf8
        guard let lower = bytes.index(bytes.startIndex, offsetBy: start, limitedBy: bytes.endIndex),
              let upper = bytes.index(bytes.startIndex, offsetBy: end, limitedBy: bytes.endIndex) else { return false }
        let prefix = "((" + condition.trimmedDescription + ") "
        var contents = source
        contents.replaceSubrange(lower..<upper, with: prefix + "|| (" + elseExpression.trimmedDescription + "))")

        return path.withTypeCheckedBuffer(contents: contents, compilerArguments: arguments) { virtual, inputs in
            let cursor = Request.cursorInfoWithoutSymbolGraph(
                file: virtual.filepath, offset: ByteCount(start + prefix.utf8.count), arguments: inputs
            )
            guard let symbol = try? cursor.sendIfNotDisabled() else { return false }
            return symbol["key.kind"]?.isEqualTo("source.lang.swift.ref.function.operator.infix") == true &&
                symbol["key.name"]?.isEqualTo("||(_:_:)") == true &&
                symbol["key.modulename"]?.isEqualTo("Swift") == true &&
                symbol["key.is_system"]?.isEqualTo(true) == true
        }
    }
}
