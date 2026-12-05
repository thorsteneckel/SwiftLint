import SwiftLintCore
import SwiftSyntax

struct CombinedIntegerExtremaRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "combined_integer_extrema",
        name: "Combined Integer Extrema",
        description: "Use Algorithms.minAndMax when optional bindings find both extrema of the same integer array",
        rationale: """
            Apple Swift Algorithms finds both extrema in one traversal. A single optional tuple binding
            preserves the empty-array branch and both integer values. The analyzer verifies the two Swift
            comparisons, immutable receiver and package overload under the project's compiler arguments.
            Floating-point signed zero, canonically equivalent strings and user-defined comparisons may
            distinguish equal extrema or make the evaluation order observable.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) { if let lo = a.min(), let hi = a.max() { print(lo, hi) } }",
            "import Algorithms\nfunc f(_ a: [Int]) { if let (lo, hi) = a.minAndMax() { print(lo, hi) } }",
        ]),
        triggeringExamples: #examples([
            "import Algorithms\nfunc f(_ a: [Int]) { if let lo = a.↓min(), let hi = a.max() { print(lo, hi) } }",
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
        guard visitor.pairs.isNotEmpty, let context = SwiftAlgorithmsContext(file: file, arguments: compilerArguments)
        else { return [] }
        return visitor.pairs.compactMap { pair in
            guard pair.canCombine(context) else { return nil }
            let location = Location(file: file, position: pair.first.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var pairs = [Pair]()

        override func visitPost(_ node: ConditionElementListSyntax) {
            if let pair = Pair(node) {
                pairs.append(pair)
            }
        }
    }
}

private extension CombinedIntegerExtremaRule {
    struct Bound {
        let binding: TokenSyntax
        let base: DeclReferenceExprSyntax
        let call: FunctionCallExprSyntax
        let method: TokenSyntax

        init?(_ condition: ConditionElementSyntax) {
            guard let optional = condition.condition.as(OptionalBindingConditionSyntax.self),
                  optional.bindingSpecifier.tokenKind == .keyword(.let), optional.typeAnnotation == nil,
                  let binding = optional.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                  let call = optional.initializer?.value.as(FunctionCallExprSyntax.self), call.arguments.isEmpty,
                  call.trailingClosure == nil, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  ["min", "max"].contains(member.declName.baseName.text),
                  let base = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
            self.binding = binding
            self.base = base
            self.call = call
            method = member.declName.baseName
        }
    }

    struct Pair {
        let conditions: ConditionElementListSyntax
        let first: Bound
        let second: Bound

        init?(_ conditions: ConditionElementListSyntax) {
            guard !conditions.hasError, conditions.count == 2, let left = conditions.first, let right = conditions.last,
                  let first = Bound(left), let second = Bound(right), first.method.text != second.method.text,
                  conditions.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.conditions = conditions
            self.first = first
            self.second = second
        }

        func canCombine(_ context: SwiftAlgorithmsContext) -> Bool {
            let path = context.path
            let args = context.arguments
            guard let type = context.types[first.base], let integer = Self.integerArrays[type],
                  type == context.types[second.base],
                  context.sameImmutableLocal(first.base.baseName, second.base.baseName),
                  [first, second].allSatisfy({ bound in
                      context.types[bound.call] == "Swift.Optional<\(integer)>" &&
                          bound.method.refersToStandardLibrarySymbol(
                              named: bound.method.text + "()", in: path, compilerArguments: args
                          )
                  }) else { return false }
            let (low, high) = first.method.text == "min" ? (first, second) : (second, first)
            let prefix = "let (\(low.binding.text), \(high.binding.text)) = "
            let call = first.base.trimmedDescription + ".minAndMax()"
            let range = conditions.algorithmsRange
            return context.verify(replacing: range, with: prefix + call) { updated, inputs, start in
                let base = start + prefix.utf8.count
                let offset = base + first.base.trimmedDescription.utf8.count + 1
                let selected = SwiftAlgorithmsContext.symbol(at: offset, in: updated, arguments: inputs)
                let types = SourceKitExpressionTypes(file: updated, compilerArguments: inputs)
                return selected?.moduleName == "Algorithms" &&
                    selected?.symbolIdentifier == "s:ST10AlgorithmsSL7ElementRpzrlE9minAndMaxAC0C0_AC3maxtSgyF" &&
                    types[base..<(base + call.utf8.count)] == "Swift.Optional<(\(integer), \(integer))>"
            }
        }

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
