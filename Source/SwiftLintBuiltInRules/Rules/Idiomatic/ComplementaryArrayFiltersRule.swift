import SwiftLintCore
import SwiftSyntax

struct ComplementaryArrayFiltersRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "complementary_array_filters",
        name: "Complementary Array Filters",
        description: "Use Algorithms.partitioned(by:) for adjacent filters with complementary integer comparisons",
        rationale: """
            Apple Swift Algorithms preserves the input order within each partition. Bind the first predicate's
            matches to the second result and its nonmatches to the first result. The analyzer checks the package
            overload, immutable array and standard integer comparisons so evaluating the predicate once per
            element preserves both original results.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) { let x = a.filter { $0 > 0 }; let y = a.filter { $0 <= 0 }; print(x, y) }",
            "import Algorithms\nfunc f(_ a: [Int]) { let (y, x) = a.partitioned(by: { $0 > 0 }); print(x, y) }",
        ]),
        triggeringExamples: #examples([
            "import Algorithms\nfunc f(_ a: [Int]) { let x = a.↓filter { $0 > 0 }; let y = a.filter { $0 <= 0 } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard visitor.pairs.isNotEmpty, let context = SwiftAlgorithmsContext(file: file, arguments: compilerArguments)
        else { return [] }
        return visitor.pairs.compactMap { first, second in
            guard first.canCombine(with: second, in: context) else { return nil }
            let location = Location(file: file, position: first.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var pairs = [(Filter, Filter)]()

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            guard node.parent?.is(CodeBlockSyntax.self) == true || node.parent?.is(ClosureExprSyntax.self) == true
            else { return }
            var previous: Filter?
            for item in node {
                let current = Filter(item)
                if let previous, let current, previous.predicate.complements(current.predicate) {
                    pairs.append((previous, current))
                }
                previous = current
            }
        }
    }
}

private extension ComplementaryArrayFiltersRule {
    struct Predicate {
        private static let inverses = ["<": ">=", ">=": "<", ">": "<=", "<=": ">", "==": "!=", "!=": "=="]

        let comparison: TokenSyntax
        let element: ExprSyntax
        let threshold: IntegerLiteralExprSyntax
        let negation: TokenSyntax?

        init?(_ closure: ClosureExprSyntax) {
            guard let parameter = Self.parameter(of: closure), closure.statements.count == 1,
                  var expression = closure.statements.first?.item.as(ExprSyntax.self) else { return nil }
            let prefix = expression.as(PrefixOperatorExprSyntax.self)
            if let prefix {
                guard prefix.operator.text == "!",
                      let tuple = prefix.expression.as(TupleExprSyntax.self), tuple.elements.count == 1,
                      let only = tuple.elements.first, only.label == nil, only.trailingComma == nil else { return nil }
                expression = only.expression
            }
            guard let infix = expression.as(InfixOperatorExprSyntax.self),
                  let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  Self.inverses[token.text] != nil,
                  let name = infix.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName.text,
                  name.utf8.elementsEqual(parameter.utf8),
                  let literal = infix.rightOperand.as(IntegerLiteralExprSyntax.self) else { return nil }
            comparison = token
            element = infix.leftOperand
            threshold = literal
            negation = prefix?.operator
        }

        private static func parameter(of closure: ClosureExprSyntax) -> String? {
            guard let signature = closure.signature else { return "$0" }
            guard let names = signature.parameterClause?.as(ClosureShorthandParameterListSyntax.self),
                  names.count == 1, let name = names.first?.name,
                  Array(signature.tokens(viewMode: .sourceAccurate)).count == 2 else { return nil }
            return name.text
        }

        func complements(_ other: Self) -> Bool {
            guard threshold.literal.text == other.threshold.literal.text else { return false }
            return (negation == nil) == (other.negation == nil)
                ? Self.inverses[comparison.text] == other.comparison.text
                : comparison.text == other.comparison.text
        }

        func usesStandardComparison(in context: SwiftAlgorithmsContext, integer: String) -> Bool {
            guard context.types[element] == integer, context.types[threshold] == integer,
                  comparison.refersToStandardLibrarySymbol(named: comparison.text + "(_:_:)", in: context.path,
                                                           compilerArguments: context.arguments) else { return false }
            return negation?.refersToStandardLibrarySymbol(
                named: "!(_:)", in: context.path, compilerArguments: context.arguments
            ) ?? true
        }
    }

    struct Filter {
        let declaration: VariableDeclSyntax
        let binding: TokenSyntax
        let base: DeclReferenceExprSyntax
        let method: TokenSyntax
        let call: FunctionCallExprSyntax
        let closure: ClosureExprSyntax
        let predicate: Predicate

        init?(_ item: CodeBlockItemSyntax) {
            guard let decl = item.item.as(VariableDeclSyntax.self), decl.bindingSpecifier.tokenKind == .keyword(.let),
                  decl.attributes.isEmpty, decl.modifiers.isEmpty, decl.bindings.count == 1,
                  let binding = decl.bindings.first, binding.typeAnnotation == nil,
                  let identifier = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let call = binding.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  call.additionalTrailingClosures.isEmpty, let closure = call.trailingClosure,
                  let predicate = Predicate(closure),
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "filter", let base = member.base?.as(DeclReferenceExprSyntax.self),
                  item.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            declaration = decl
            self.binding = identifier
            self.base = base
            method = member.declName.baseName
            self.call = call
            self.closure = closure
            self.predicate = predicate
        }

        func canCombine(with other: Self, in context: SwiftAlgorithmsContext) -> Bool {
            guard let type = context.types[base], let integer = Self.integerArrays[type],
                  type == context.types[other.base], context.sameImmutableLocal(base.baseName, other.base.baseName),
                  [self, other].allSatisfy({ filter in
                      context.types[filter.call] == type && filter.predicate.usesStandardComparison(
                          in: context, integer: integer
                      ) && filter.method.refersToStandardLibrarySymbol(
                          named: "filter(_:)", in: context.path, compilerArguments: context.arguments
                      )
                  }) else { return false }
            let prefix = "let (\(other.binding.text), \(binding.text)) = "
            let call = base.trimmedDescription + ".partitioned(by: " + closure.trimmedDescription + ")"
            let range = declaration.algorithmsRange.lowerBound..<other.declaration.algorithmsRange.upperBound
            return context.verify(replacing: range, with: prefix + call) { updated, args, start in
                let baseOffset = start + prefix.utf8.count
                let selected = SwiftAlgorithmsContext.symbol(at: baseOffset + base.trimmedDescription.utf8.count + 1,
                                                             in: updated, arguments: args)
                let types = SourceKitExpressionTypes(file: updated, compilerArguments: args)
                let expected = "(falseElements: \(type), trueElements: \(type))"
                return selected?.moduleName == "Algorithms" &&
                    selected?.symbolIdentifier == Self.partitionedByUSR &&
                    types[baseOffset..<(baseOffset + call.utf8.count)] == expected
            }
        }

        private static let partitionedByUSR =
            "s:Sl10AlgorithmsE11partitioned2bySay7ElementQzG13falseElements_AF04trueF0tSbAEKXE_tKF"

        private static let integerArrays = Dictionary(uniqueKeysWithValues: [
            "Int",
            "UInt",
            "Int8",
            "UInt8",
            "Int16",
            "UInt16",
            "Int32",
            "UInt32",
            "Int64",
            "UInt64",
            "Int128",
            "UInt128",
        ].map { ("Swift.Array<Swift." + $0 + ">", "Swift." + $0) })
    }
}
