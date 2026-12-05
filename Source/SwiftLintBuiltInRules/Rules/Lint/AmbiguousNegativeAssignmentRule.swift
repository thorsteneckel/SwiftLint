import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftSyntax

struct AmbiguousNegativeAssignmentRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "ambiguous_negative_assignment",
        name: "Ambiguous Negative Assignment",
        description: "Check whether this negative assignment should subtract the step from the current value",
        rationale: """
            In one branch, `total += step` preserves the previous total. In the other, `total = -step` discards it.
            When the branches otherwise mirror each other, review whether subtraction was intended.
            The rule checks standard signed arithmetic on a local variable and a matching stable step.
            A reset can be intentional, so there is no automatic correction.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func f(_ add: Bool, _ start: Int, _ step: Int) -> Int {
                var total = start
                if add { total += step } else { total -= step }
                return total
            }
            """,
            """
            func f(_ flag: Bool, _ start: Int, _ step: Int) -> Int {
                var total = start
                if flag { total = step } else { total = -step }
                return total
            }
            """,
            """
            func f(_ add: Bool, _ step: Int) -> Int {
                var total = 0
                if add { total += step } else { total = -step }
                return total
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f(_ add: Bool, _ start: Int, _ step: Int) -> Int {
                var total = start
                if add { total += step } else { total ↓= -step }
                return total
            }
            """,
            """
            func f(_ descending: Bool, _ start: Double) -> Double {
                var total = start
                if descending { total ↓= -1.5 } else { total -= 1.5 }
                return total
            }
            """,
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
        let sites = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.sites)
        guard sites.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return sites.compactMap { site in
            guard site.usesSignedArithmetic(types: types, path: path, arguments: compilerArguments) else { return nil }
            let position = site.equal.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var sites = [Site]()

        override func visitPost(_ node: IfExprSyntax) {
            guard !node.hasError, let other = node.elseBody?.as(CodeBlockSyntax.self),
                  let first = node.body.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
                  let second = other.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
                  let site = Site(branch: node, write: first, update: second) ??
                      Site(branch: node, write: second, update: first) else { return }
            sites.append(site)
        }
    }
}

private struct Site {
    let equal: TokenSyntax
    let negative: PrefixOperatorExprSyntax
    let update: TokenSyntax
    let step: ExprSyntax

    init?(branch: IfExprSyntax, write: InfixOperatorExprSyntax, update: InfixOperatorExprSyntax) {
        guard let assignment = write.operator.as(AssignmentExprSyntax.self),
              let negative = write.rightOperand.as(PrefixOperatorExprSyntax.self), negative.operator.text == "-",
              let operation = update.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+=", "-="].contains(operation.text),
              let local = write.leftOperand.localBinding?.as(PatternBindingSyntax.self),
              let variable = local.parent?.parent?.as(VariableDeclSyntax.self),
              variable.bindingSpecifier.tokenKind == .keyword(.var), let initial = local.initializer?.value,
              update.leftOperand.localBinding?.id == local.id, negative.expression.matchesStep(update.rightOperand),
              !branch.conditions.tokens(viewMode: .sourceAccurate).contains(where: {
                  $0.parent?.as(ExprSyntax.self)?.localBinding?.id == local.id
              }) else { return nil }
        if initial.numericLiteral == 0,
           variable.parent?.lastToken(viewMode: .sourceAccurate)?.nextToken(viewMode: .sourceAccurate)?.id ==
               branch.ifKeyword.id {
            return nil
        }
        equal = assignment.equal
        self.negative = negative
        self.update = operation
        step = update.rightOperand
    }

    func usesSignedArithmetic(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        let signed: Set<String> = [
            "Swift.Int",
            "Swift.Int8",
            "Swift.Int16",
            "Swift.Int32",
            "Swift.Int64",
            "Swift.Int128",
            "Swift.Float16",
            "Swift.Float",
            "Swift.Double",
            "Swift.Float80",
        ]
        guard let type = types[step], signed.contains(type), types[negative] == type else { return false }
        // SourceKit resolves a signed literal directly to its numeric type, without applying a prefix operator.
        let symbol = negative.expression.numericLiteral == nil ? "-(_:)" : String(type.dropFirst("Swift.".count))
        return negative.operator.refersToStandardLibrarySymbol(named: symbol, in: path, compilerArguments: arguments) &&
            update.refersToStandardLibrarySymbol(named: update.text + "(_:_:)", in: path, compilerArguments: arguments)
    }
}

private extension ExprSyntax {
    var numericLiteral: Double? {
        if let integer = `as`(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
            return Double(integer)
        }
        guard let fraction = `as`(FloatLiteralExprSyntax.self) else { return nil }
        return Double(fraction.literal.text.replacingOccurrences(of: "_", with: ""))
    }

    func matchesStep(_ other: ExprSyntax) -> Bool {
        if let literal = numericLiteral {
            return literal != 0 && trimmedDescription == other.trimmedDescription
        }
        guard let localBinding, localBinding.id == other.localBinding?.id else { return false }
        if localBinding.is(FunctionParameterSyntax.self) {
            return true
        }
        return localBinding.parent?.parent?.as(VariableDeclSyntax.self)?.bindingSpecifier.tokenKind == .keyword(.let)
    }

    var localBinding: Syntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names):
                guard let found = names.first?.syntax else { return nil }
                if let parameter = found.as(FunctionParameterSyntax.self), parameter.attributes.isEmpty,
                   !parameter.type.is(AttributedTypeSyntax.self) {
                    return Syntax(parameter)
                }
                guard let binding = found.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                      binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
                      variable.attributes.isEmpty, variable.modifiers.isEmpty,
                      let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
                      scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) else { return nil }
                return Syntax(binding)
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }
}
