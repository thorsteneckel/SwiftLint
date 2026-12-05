import Foundation
import SwiftLexicalLookup
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct InvariantDictionaryLoopKeyRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invariant_dictionary_loop_key",
        name: "Invariant Dictionary Loop Key",
        description: "Every iteration overwrites the same dictionary entry with the current element",
        rationale: """
            Assigning each element to the same key retains only the last value. Choose an element-dependent key,
            or express the selection of the last value directly. The analyzer checks a simple assignment to an
            ordinary local dictionary with a fixed Int or String key, and verifies at least two iterations.
            Updates that read the existing entry and documented assignments can express intentional behavior.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            func f() -> [Int: Int] {
                var out = [Int: Int]()
                for value in [2, 4] { out[value] = value }
                return out
            }
            """,
            """
            func f() -> [String: Int] {
                var out = [String: Int]()
                for value in [2, 4] { out["total", default: 0] += value }
                return out
            }
            """,
            """
            func f() -> [String: Int] {
                var out = [String: Int]()
                for value in [2] { out["sensor"] = value }
                return out
            }
            """,
            """
            func f() -> [String: Int] {
                var out = [String: Int]()
                // Keep the most recent reading for this sensor.
                for value in [2, 4] { out["sensor"] = value }
                return out
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func f() -> [String: Int] {
                var out = [String: Int]()
                for value in [2, 4] { out[↓"sensor"] = value }
                return out
            }
            """,
            """
            func f(_ key: Int) -> [Int: Int] {
                var out = [Int: Int]()
                for value in 1...3 { out[↓key] = value }
                return out
            }
            """,
            """
            func f(_ values: ArraySlice<Int>) -> [String: Int] {
                var out = [String: Int]()
                guard values.count >= 2 else { return out }
                for value in values { out[↓"sensor"] = value }
                return out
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
        let assignments = Visitor(viewMode: .sourceAccurate).walk(tree: tree, handler: \.assignments)
        guard assignments.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return assignments.compactMap { assignment in
            guard assignment.isStandard(types: types, path: path, arguments: compilerArguments) else { return nil }
            let position = assignment.key.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private final class Visitor: SyntaxVisitor {
        var assignments = [Assignment]()

        override func visitPost(_ loop: ForStmtSyntax) {
            if let assignment = Assignment(loop) {
                assignments.append(assignment)
            }
        }
    }
}

private struct Assignment {
    let subscriptCall: SubscriptCallExprSyntax
    let key: ExprSyntax
    let value: ExprSyntax
    let multiplicity: Multiplicity

    init?(_ loop: ForStmtSyntax) {
        guard !loop.hasError, loop.tryKeyword == nil, loop.awaitKeyword == nil, loop.caseKeyword == nil,
              loop.whereClause == nil, let pattern = loop.pattern.as(IdentifierPatternSyntax.self),
              let expression = loop.body.statements.onlyElement?.item.as(InfixOperatorExprSyntax.self),
              expression.operator.is(AssignmentExprSyntax.self), expression.rightOperand.declaration?.id == pattern.id,
              let call = expression.leftOperand.as(SubscriptCallExprSyntax.self), call.trailingClosure == nil,
              let argument = call.arguments.onlyElement, argument.label == nil,
              argument.expression.isStableKey(before: loop), let storage = call.calledExpression.plainBinding,
              storage.parent?.parent?.as(VariableDeclSyntax.self)?.bindingSpecifier.tokenKind == .keyword(.var),
              !loop.tokens(viewMode: .sourceAccurate).contains(where: {
                  $0.leadingTrivia.contains(where: \.isComment) || $0.trailingTrivia.contains(where: \.isComment)
              }), let multiplicity = Multiplicity(loop) else { return nil }
        subscriptCall = call
        key = argument.expression
        value = expression.rightOperand
        self.multiplicity = multiplicity
    }

    func isStandard(types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
        guard let keyType = types[key], ["Swift.Int", "Swift.String"].contains(keyType),
              let valueType = types[value], ["Swift.Int", "Swift.String", "Swift.Bool"].contains(valueType),
              types[subscriptCall.calledExpression] == "Swift.Dictionary<\(keyType), \(valueType)>",
              subscriptCall.leftSquare.refersToStandardLibrarySymbol(
                  named: "subscript(_:)", in: path, compilerArguments: arguments
              )
        else { return false }
        return multiplicity.isStandard(types: types, value: valueType, path: path, arguments: arguments)
    }
}

private struct Multiplicity {
    let sequence: ExprSyntax
    var range = false
    var symbols = [(TokenSyntax, String)]()

    init?(_ loop: ForStmtSyntax) {
        sequence = loop.sequence
        let definition = sequence.constantBinding?.initializer?.value ?? sequence
        if let literal = definition.as(ArrayExprSyntax.self), literal.elements.count >= 2,
           literal.elements.allSatisfy(\.expression.isSimpleLiteral) {
            return
        }
        if let comparison = definition.as(InfixOperatorExprSyntax.self),
           let token = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator,
           let lower = comparison.leftOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue,
           let upper = comparison.rightOperand.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue,
           lower >= 0, lower < upper, token.text == "..." || (token.text == "..<" && upper - lower > 1) {
            symbols.append((token, token.text + "(_:_:)"))
            range = true
            return
        }
        guard sequence.constantBinding != nil || sequence.isPlainParameter,
              let item = loop.parent?.as(CodeBlockItemSyntax.self),
              let siblings = item.parent?.as(CodeBlockItemListSyntax.self),
              let index = siblings.index(of: item) else { return nil }
        for earlier in siblings[..<index].reversed() {
            if let conditions = earlier.item.as(GuardStmtSyntax.self)?.conditions,
               let check = conditions.provesMultiple(sequence) {
                symbols = check
                return
            }
        }
        guard let block = siblings.parent?.as(CodeBlockSyntax.self), let branch = block.parent?.as(IfExprSyntax.self),
              branch.body.id == block.id, let check = branch.conditions.provesMultiple(sequence) else { return nil }
        symbols = check
    }

    func isStandard(types: SourceKitExpressionTypes, value: String, path: URL, arguments: [String]) -> Bool {
        let expected = range ? ["Swift.Range<Swift.Int>", "Swift.ClosedRange<Swift.Int>"]
            : ["Swift.Array<\(value)>", "Swift.ArraySlice<\(value)>"]
        guard let type = types[sequence], expected.contains(type) else { return false }
        return symbols.allSatisfy { token, name in
            token.refersToStandardLibrarySymbol(named: name, in: path, compilerArguments: arguments)
        }
    }
}

private extension ConditionElementListSyntax {
    func provesMultiple(_ sequence: ExprSyntax) -> [(TokenSyntax, String)]? {
        guard let expression = onlyElement?.condition.as(InfixOperatorExprSyntax.self),
              let token = expression.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return nil }
        let count: MemberAccessExprSyntax?
        let literal: IntegerLiteralExprSyntax?
        let comparison: String
        if let member = expression.leftOperand.as(MemberAccessExprSyntax.self) {
            count = member
            literal = expression.rightOperand.as(IntegerLiteralExprSyntax.self)
            comparison = token.text
        } else {
            count = expression.rightOperand.as(MemberAccessExprSyntax.self)
            literal = expression.leftOperand.as(IntegerLiteralExprSyntax.self)
            comparison = ["<": ">", "<=": ">="][token.text] ?? ""
        }
        guard let count, count.declName.baseName.text == "count", let binding = sequence.declaration,
              count.base?.declaration?.id == binding.id, let number = literal?.representedLiteralValue,
              (comparison == ">" && number >= 1) || (comparison == ">=" && number >= 2) else { return nil }
        return [(count.declName.baseName, "count"), (token, token.text + "(_:_:)")]
    }
}

private extension ExprSyntax {
    var isSimpleLiteral: Bool {
        `is`(IntegerLiteralExprSyntax.self) || `is`(BooleanLiteralExprSyntax.self) ||
            `as`(StringLiteralExprSyntax.self)?.representedLiteralValue != nil
    }

    func isStableKey(before loop: ForStmtSyntax) -> Bool {
        if isSimpleLiteral || isPlainParameter {
            return true
        }
        guard let constantBinding else { return false }
        return constantBinding.positionAfterSkippingLeadingTrivia < loop.positionAfterSkippingLeadingTrivia
    }

    var declaration: Syntax? {
        guard let name = `as`(DeclReferenceExprSyntax.self)?.baseName, let identifier = Identifier(name)
        else { return nil }
        for result in lookup(identifier) {
            switch result {
            case let .fromScope(_, names): return names.first.map { Syntax($0.syntax) }
            case .lookForImplicitClosureParameters: continue
            default: return nil
            }
        }
        return nil
    }

    var isPlainParameter: Bool {
        guard let parameter = declaration?.as(FunctionParameterSyntax.self) else { return false }
        return parameter.attributes.isEmpty && !parameter.type.is(AttributedTypeSyntax.self)
    }

    var plainBinding: PatternBindingSyntax? {
        guard let binding = declaration?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
              binding.accessorBlock == nil, let variable = binding.parent?.parent?.as(VariableDeclSyntax.self),
              variable.attributes.isEmpty, variable.modifiers.isEmpty,
              let scope = variable.parent?.as(CodeBlockItemSyntax.self)?.parent?.parent,
              scope.is(CodeBlockSyntax.self) || scope.is(ClosureExprSyntax.self) else { return nil }
        return binding
    }

    var constantBinding: PatternBindingSyntax? {
        guard let binding = plainBinding,
              binding.parent?.parent?.as(VariableDeclSyntax.self)?.bindingSpecifier.tokenKind == .keyword(.let)
        else { return nil }
        return binding
    }
}
