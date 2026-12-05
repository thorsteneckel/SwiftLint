import SwiftLintCore
import SwiftSyntax

struct AdjacentPairIterationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "adjacent_pair_iteration",
        name: "Adjacent Pair Iteration",
        description: "Use Algorithms.adjacentPairs when a loop zips an array with its own one-element offset",
        rationale: """
            Apple Swift Algorithms provides adjacentPairs() for overlapping consecutive pairs. On an
            immutable standard array, zipping the array with itself after dropping one element visits those
            same pairs. The analyzer verifies the selected Swift operations and the Algorithms method
            available to the target. Custom and single-pass sequences, different inputs and other offsets
            are excluded. The rule does not add a package dependency or an import.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) { for (x, y) in zip(a, a.dropFirst()) { print(x, y) } }",
            "import Algorithms\nfunc f(_ a: [Int]) { for (x, y) in a.adjacentPairs() { print(x, y) } }",
        ]),
        triggeringExamples: #examples([
            "import Algorithms\nfunc f(_ a: [Int]) { for (x, y) in ↓zip(a, a.dropFirst()) { print(x, y) } }",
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
        guard visitor.loops.isNotEmpty, let context = SwiftAlgorithmsContext(file: file, arguments: compilerArguments)
        else { return [] }
        return visitor.loops.compactMap { loop in
            guard loop.canUseAdjacentPairs(context) else { return nil }
            let location = Location(file: file, position: loop.zipName.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var loops = [Loop]()

        override func visitPost(_ node: ForStmtSyntax) {
            if let loop = Loop(node) {
                loops.append(loop)
            }
        }
    }
}

private extension AdjacentPairIterationRule {
    struct Loop {
        let sequence: FunctionCallExprSyntax
        let zipName: TokenSyntax
        let base: DeclReferenceExprSyntax
        let shifted: DeclReferenceExprSyntax
        let drop: TokenSyntax
        let dropLast: TokenSyntax?

        init?(_ node: ForStmtSyntax) {
            guard !node.hasError, node.tryKeyword == nil, node.awaitKeyword == nil,
                  let zip = node.sequence.as(FunctionCallExprSyntax.self), zip.arguments.count == 2,
                  zip.trailingClosure == nil, zip.arguments.allSatisfy({ $0.label == nil }),
                  let first = zip.arguments.first?.expression, let last = zip.arguments.last?.expression,
                  let right = Self.dropping(last, name: "dropFirst"), let name = Self.zipName(zip.calledExpression),
                  zip.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            if let direct = first.as(DeclReferenceExprSyntax.self) {
                base = direct
                dropLast = nil
            } else if let left = Self.dropping(first, name: "dropLast") {
                base = left.base
                dropLast = left.name
            } else {
                return nil
            }
            sequence = zip
            zipName = name
            shifted = right.base
            drop = right.name
        }

        func canUseAdjacentPairs(_ context: SwiftAlgorithmsContext) -> Bool {
            let path = context.path
            let args = context.arguments
            guard let array = context.types[base], array.hasPrefix("Swift.Array<"),
                  context.types[shifted] == array, context.sameImmutableLocal(base.baseName, shifted.baseName),
                  zipName.refersToStandardLibrarySymbol(named: "zip(_:_:)", in: path, compilerArguments: args),
                  drop.refersToStandardLibrarySymbol(named: "dropFirst(_:)", in: path, compilerArguments: args),
                  dropLast?.refersToStandardLibrarySymbol(
                      named: "dropLast(_:)", in: path, compilerArguments: args
                  ) != false
            else { return false }
            let replacement = base.trimmedDescription + ".adjacentPairs()"
            return context.verify(replacing: sequence.algorithmsRange, with: replacement) { updated, inputs, start in
                let offset = start + base.trimmedDescription.utf8.count + 1
                let method = SwiftAlgorithmsContext.symbol(at: offset, in: updated, arguments: inputs)
                let types = SourceKitExpressionTypes(file: updated, compilerArguments: inputs)
                return method?.moduleName == "Algorithms" &&
                    method?.symbolIdentifier == "s:Sl10AlgorithmsE13adjacentPairsAA08AdjacentC10CollectionVyxGyF" &&
                    types[start..<(start + replacement.utf8.count)] == "Algorithms.AdjacentPairsCollection<\(array)>"
            }
        }

        private static func zipName(_ expression: ExprSyntax) -> TokenSyntax? {
            if let name = expression.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "zip" {
                return name
            }
            guard let member = expression.as(MemberAccessExprSyntax.self),
                  member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift",
                  member.declName.baseName.text == "zip" else { return nil }
            return member.declName.baseName
        }

        private static func dropping(
            _ expression: ExprSyntax, name: String
        ) -> (base: DeclReferenceExprSyntax, name: TokenSyntax)? {
            guard let call = expression.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  call.arguments.isEmpty || call.arguments.onlyElement.map({
                      $0.label == nil && $0.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "1"
                  }) == true, let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == name, let base = member.base?.as(DeclReferenceExprSyntax.self)
            else { return nil }
            return (base, member.declName.baseName)
        }
    }
}
