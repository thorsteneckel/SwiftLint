import SwiftLintCore
import SwiftSyntax

struct RedundantArrayLiteralInitRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_array_literal_init",
        name: "Redundant Array Literal Init",
        description: "Use the array literal directly when its initializer adds no type information",
        rationale: """
            Wrapping an array literal in the standard sequence initializer is redundant when the binding or
            return context preserves the array's element type. A generic constructor can supply important type
            information. An array constructor in a function argument can also select a different overload
            from a bare literal. This analyzer leaves those contexts alone.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "let values = Array<UInt8>([1, 2])",
            "let values: [Any] = Array<UInt8>([1, 2])",
            "let values = Array(1...3)",
            "func use(_ a: [Int]) {}\nfunc use(_ s: Set<Int>) {}\nfunc f() { use(Array([1, 2])) }",
        ]),
        triggeringExamples: #examples([
            "let values = ↓Array([1, 2])",
            "let bytes: [UInt8] = ↓Array<UInt8>([1, 2])",
            "func values() -> [Int] { return ↓Array([]) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = LiteralInitializers(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let initializers = StandardArrayInitializers.positions(
            in: file, path: path, compilerArguments: compilerArguments
        )
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard initializers.contains(candidate.position), let type = types[candidate.literal],
                  type.hasPrefix("Swift.Array<"), type == types[candidate.call] else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: candidate.position)
            )
        }
    }
}

private struct ArrayLiteralCandidate {
    let call: FunctionCallExprSyntax
    let literal: ArrayExprSyntax
    let position: AbsolutePosition
}

private final class LiteralInitializers: SyntaxVisitor {
    var candidates = [ArrayLiteralCandidate]()

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard node.trailingClosure == nil, let argument = node.arguments.onlyElement, argument.label == nil,
              let literal = argument.expression.as(ArrayExprSyntax.self),
              let constructor = ArrayConstructor(node.calledExpression),
              preservesContext(of: node, constructor, literal)
        else { return .visitChildren }
        candidates.append(ArrayLiteralCandidate(call: node, literal: literal, position: constructor.position))
        return .visitChildren
    }

    private func preservesContext(
        of call: FunctionCallExprSyntax, _ constructor: ArrayConstructor, _ literal: ArrayExprSyntax
    ) -> Bool {
        if let binding = call.parent?.as(InitializerClauseSyntax.self)?.parent?.as(PatternBindingSyntax.self),
           binding.pattern.is(IdentifierPatternSyntax.self),
           binding.parent?.parent?.as(VariableDeclSyntax.self)?.attributes.isEmpty == true {
            if let type = binding.typeAnnotation?.type {
                return constructor.acceptsContext(type)
            }
            return constructor.isInferred && !literal.elements.isEmpty
        }
        guard call.parent?.is(ReturnStmtSyntax.self) == true else { return false }
        for ancestor in sequence(first: Syntax(call), next: { $0.parent }) {
            if let function = ancestor.as(FunctionDeclSyntax.self) {
                return function.signature.returnClause.map { constructor.acceptsContext($0.type) } == true
            }
            if ancestor.is(ClosureExprSyntax.self) || ancestor.is(AccessorDeclSyntax.self) {
                return false
            }
        }
        return false
    }
}

private struct ArrayConstructor {
    let position: AbsolutePosition
    private var element: String?
    private var contextual = false
    var isInferred: Bool { element == nil && !contextual }

    init?(_ expression: ExprSyntax) {
        var base = expression
        let explicitInit = expression.as(MemberAccessExprSyntax.self)?.declName.baseName.text == "init"
        var position = expression.positionAfterSkippingLeadingTrivia
        if explicitInit, let member = expression.as(MemberAccessExprSyntax.self) {
            position = member.declName.positionAfterSkippingLeadingTrivia
            guard let receiver = member.base else {
                self.position = position
                contextual = true
                return
            }
            base = receiver
        }
        if let specialization = base.as(GenericSpecializationExprSyntax.self) {
            guard let type = specialization.genericArgumentClause.arguments.onlyElement else { return nil }
            element = type.argument.trimmedDescription
            base = specialization.expression
        }
        if let array = base.as(ArrayExprSyntax.self), let type = array.elements.onlyElement {
            element = type.expression.trimmedDescription
        } else if let member = base.as(MemberAccessExprSyntax.self),
                  member.base?.trimmedDescription == "Swift", member.declName.baseName.text == "Array" {
            if !explicitInit {
                position = member.declName.positionAfterSkippingLeadingTrivia
            }
        } else if base.as(DeclReferenceExprSyntax.self)?.baseName.text != "Array" {
            return nil
        }
        self.position = position
    }

    func acceptsContext(_ type: TypeSyntax) -> Bool {
        let contextElement: String?
        if let array = type.as(ArrayTypeSyntax.self) {
            contextElement = array.element.trimmedDescription
        } else if let named = type.as(IdentifierTypeSyntax.self), named.name.text == "Array" {
            contextElement = named.genericArgumentClause?.arguments.onlyElement?.argument.trimmedDescription
        } else if let member = type.as(MemberTypeSyntax.self),
                  member.baseType.trimmedDescription == "Swift", member.name.text == "Array" {
            contextElement = member.genericArgumentClause?.arguments.onlyElement?.argument.trimmedDescription
        } else {
            return false
        }
        guard let contextElement else { return false }
        return element == nil || element == contextElement
    }
}
