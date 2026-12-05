import Foundation
import SwiftLintCore
import SwiftSyntax

struct UnchangedWhileConditionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unchanged_while_condition",
        name: "Unchanged While Condition",
        description: "An immutable local Boolean cannot change between evaluations of this while condition",
        rationale: """
            A plain parameter or stored local Boolean constant is a snapshot. If it allows entry, this loop has
            no normal exit. The analyzer checks a direct or negated condition with an empty body, an unlabeled
            continue or standard printing of literal values. Calls, computed properties and other control flow
            can require a separate liveness analysis.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ ready: Bool) { while ready { break } }",
            "func f() { var ready = true; while ready { ready = false } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ ready: Bool) { while ↓ready {} }",
            "func f(_ done: Bool) { while ↓!done { print(\"waiting\"); continue } }",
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
            guard types[candidate.flag] == "Swift.Bool", candidate.flag.baseName.refersToImmutableLocalValue(
                in: file, path: path, compilerArguments: compilerArguments
            ), candidate.resolvesOperations(types, path: path, arguments: compilerArguments) else { return nil }
            var visited = Set<Int>()
            let initializer = visitor.constants.value(
                of: ExprSyntax(candidate.flag), in: path, arguments: compilerArguments, visited: &visited
            )
            if let known = initializer?.as(BooleanLiteralExprSyntax.self),
               (known.literal.tokenKind == .keyword(.true)) == (candidate.negation != nil) {
                return nil
            }
            let location = Location(file: file, position: candidate.condition.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension UnchangedWhileConditionRule {
    struct Candidate {
        let condition: ExprSyntax
        let flag: DeclReferenceExprSyntax
        let negation: TokenSyntax?
        let prints: [FunctionCallExprSyntax]

        init?(_ node: WhileStmtSyntax) {
            guard let condition = node.conditions.onlyElement?.condition.as(ExprSyntax.self) else { return nil }
            if let ref = condition.as(DeclReferenceExprSyntax.self) {
                flag = ref
                negation = nil
            } else {
                guard let prefix = condition.as(PrefixOperatorExprSyntax.self), prefix.operator.text == "!",
                      let ref = prefix.expression.as(DeclReferenceExprSyntax.self) else { return nil }
                flag = ref
                negation = prefix.operator
            }
            var prints = [FunctionCallExprSyntax]()
            for item in node.body.statements {
                if let jump = item.item.as(ContinueStmtSyntax.self), jump.label == nil {
                    continue
                }
                guard let call = item.item.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
                      let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName, name.text == "print",
                      call.arguments.allSatisfy({ $0.label == nil && Self.isLiteral($0.expression) })
                else { return nil }
                prints.append(call)
            }
            self.condition = condition
            self.prints = prints
        }

        func resolvesOperations(_ types: SourceKitExpressionTypes, path: URL, arguments: [String]) -> Bool {
            if let negation, !negation.refersToStandardLibrarySymbol(
                named: "!(_:)", in: path, compilerArguments: arguments
            ) {
                return false
            }
            return prints.allSatisfy { call in
                guard let name = call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName,
                      name.refersToStandardLibrarySymbol(
                          named: "print(_:separator:terminator:)", in: path, compilerArguments: arguments
                      ) else { return false }
                return call.arguments.allSatisfy {
                    types[$0.expression].map { ["Swift.Int", "Swift.Bool", "Swift.String"].contains($0) } == true
                }
            }
        }

        private static func isLiteral(_ expr: ExprSyntax) -> Bool {
            if let string = expr.as(StringLiteralExprSyntax.self) {
                return string.segments.allSatisfy { $0.is(StringSegmentSyntax.self) }
            }
            return expr.is(BooleanLiteralExprSyntax.self) || expr.is(IntegerLiteralExprSyntax.self)
        }
    }

    final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var candidates = [Candidate]()

        override func visitPost(_ node: VariableDeclSyntax) {
            constants.record(node)
        }

        override func visitPost(_ node: WhileStmtSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
