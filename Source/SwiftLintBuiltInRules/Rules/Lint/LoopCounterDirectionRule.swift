import Foundation
import SwiftLintCore
import SwiftSyntax

struct LoopCounterDirectionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "loop_counter_direction",
        name: "Loop Counter Direction",
        description: "A loop's counter update should approach its termination boundary",
        rationale: """
            A strictly decreasing counter cannot cross its upper bound when the loop requires the counter to stay
            below it. The same applies to an increasing counter and a lower bound. Check a freshly initialized
            local integer, the first condition, and one unconditional standard update, optionally accompanied by
            printing that integer. A step need not land exactly on the boundary.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f() { var i = 0; while i < 10 { i += 3 } }",
            "func f() { var i = 0; while i < 10 { if i < -4 { break }; i -= 2 } }",
        ]),
        triggeringExamples: #examples([
            "func f() { var i = 0; while i < 10 { print(i); i ↓-= 2 } }",
            "func f() { var i = 4; repeat { i ↓+= 1 } while 0 < i }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard candidate.matches(types, file: file, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.update.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension LoopCounterDirectionRule {
    struct Print {
        let function: TokenSyntax
        let reference: DeclReferenceExprSyntax

        init?(_ item: CodeBlockItemSyntax) {
            guard let call = item.item.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, argument.label == nil,
                  let reference = argument.expression.as(DeclReferenceExprSyntax.self),
                  let function = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                  function.text == "print" else { return nil }
            self.function = function
            self.reference = reference
        }
    }

    struct Candidate {
        let keyword: TokenSyntax
        let test: DeclReferenceExprSyntax
        let comparison: TokenSyntax
        let limit: ExprSyntax
        let counter: DeclReferenceExprSyntax
        let update: TokenSyntax
        let step: ExprSyntax
        let prints: [Print]
        let upperBound: Bool

        init?(keyword: TokenSyntax, condition: ExprSyntax, body: CodeBlockSyntax) {
            guard let predicate = condition.as(InfixOperatorExprSyntax.self),
                  let comparison = predicate.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["<", "<=", ">", ">="].contains(comparison.text) else { return nil }
            let left = predicate.leftOperand.as(DeclReferenceExprSyntax.self)
            guard let variable = left ?? predicate.rightOperand.as(DeclReferenceExprSyntax.self) else { return nil }
            let limit = left == nil ? predicate.leftOperand : predicate.rightOperand
            guard limit.signedIntegerLiteralValue != nil else { return nil }
            let operations = body.statements.compactMap { $0.item.as(InfixOperatorExprSyntax.self) }
            let prints = body.statements.compactMap(Print.init)
            guard let operation = operations.onlyElement, body.statements.count == prints.count + 1,
                  let counter = operation.leftOperand.as(DeclReferenceExprSyntax.self),
                  let update = operation.operator.as(BinaryOperatorExprSyntax.self)?.operator,
                  ["+=", "-="].contains(update.text),
                  let stride = operation.rightOperand.signedIntegerLiteralValue, stride != 0 else { return nil }
            upperBound = (left != nil) == comparison.text.hasPrefix("<")
            let increases = (update.text == "+=") == (stride > 0)
            guard upperBound != increases else { return nil }
            self.keyword = keyword
            test = variable
            self.comparison = comparison
            self.limit = limit
            self.counter = counter
            self.update = update
            step = operation.rightOperand
            self.prints = prints
        }

        func matches(_ types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            guard let binding = MutableLocalBinding(test, file: file, path: path, arguments: arguments),
                  let declaration = binding.variable, let first = declaration.bindings.onlyElement?.initializer?.value,
                  let item = declaration.parent?.as(CodeBlockItemSyntax.self),
                  item.nextToken(viewMode: .sourceAccurate)?.positionAfterSkippingLeadingTrivia ==
                      keyword.positionAfterSkippingLeadingTrivia,
                  let initial = first.signedIntegerLiteralValue, let bound = limit.signedIntegerLiteralValue,
                  entersLoop(initial: initial, bound: bound), let type = types[test],
                  type.hasPrefix("Swift.Int") || type.hasPrefix("Swift.UInt"),
                  types[limit] == type, types[first] == type, types[counter] == type, types[step] == type,
                  let updated = MutableLocalBinding(counter, file: file, path: path, arguments: arguments),
                  updated.position == binding.position
            else { return false }
            guard [comparison, update].allSatisfy({ token in
                token.refersToStandardLibrarySymbol(
                    named: token.text + "(_:_:)", in: path, compilerArguments: arguments
                )
            }) else { return false }
            return prints.allSatisfy { call in
                call.function.refersToStandardLibrarySymbol(
                    named: "print(_:separator:terminator:)", in: path, compilerArguments: arguments
                ) &&
                    MutableLocalBinding(call.reference, file: file, path: path, arguments: arguments)?.position ==
                    binding.position
            }
        }

        private func entersLoop(initial: Int64, bound: Int64) -> Bool {
            if initial == bound {
                return comparison.text.hasSuffix("=")
            }
            return upperBound ? initial < bound : initial > bound
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: WhileStmtSyntax) {
            if let condition = node.conditions.onlyElement?.condition.as(ExprSyntax.self),
               let candidate = Candidate(keyword: node.whileKeyword, condition: condition, body: node.body) {
                candidates.append(candidate)
            }
        }

        override func visitPost(_ node: RepeatStmtSyntax) {
            if let candidate = Candidate(keyword: node.repeatKeyword, condition: node.condition, body: node.body) {
                candidates.append(candidate)
            }
        }
    }
}
