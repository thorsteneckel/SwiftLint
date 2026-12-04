import Foundation
import SwiftLintCore
import SwiftSyntax

struct UnchangedReduceAccumulatorRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unchanged_reduce_accumulator",
        name: "Unchanged Reduce Accumulator",
        description: "A reduction that only returns its accumulator yields the initial value",
        rationale: """
            A reduction over an array should normally combine the next element with the accumulated value.
            The analyzer checks the standard reduce method, the accumulator’s value type and the identity
            of the returned closure parameter. A closure that updates a reference or performs another operation
            can have observable effects.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) -> Int { return a.reduce(0) { acc, item in acc + item } }",
            "func f(_ a: [Int]) -> Int { return a.reduce(0) { acc, item in print(item); return acc } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) -> Int { return a.↓reduce(0) { acc, _ in acc } }",
            "func f(_ a: [Int]) -> Int { return a.↓reduce(0, { acc, _ in return acc }) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        let locations = StandardArrayReduction.positions(
            in: file, seedLabel: nil, compilerArguments: compilerArguments, matching: Self.returnsAccumulator
        )
        return locations.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private static func returnsAccumulator(_ closure: ClosureExprSyntax, path: URL, arguments: [String]) -> Bool {
        guard let item = closure.statements.onlyElement?.item else { return false }
        let reference: DeclReferenceExprSyntax?
        if let statement = item.as(ReturnStmtSyntax.self) {
            reference = statement.expression?.as(DeclReferenceExprSyntax.self)
        } else {
            reference = item.as(DeclReferenceExprSyntax.self)
        }

        let first: TokenSyntax?
        switch closure.signature?.parameterClause {
        case let .simpleInput(parameters):
            first = parameters.count == 2 ? parameters.first?.name : nil
        case let .parameterClause(clause):
            let parameter = clause.parameters.count == 2 ? clause.parameters.first : nil
            first = parameter?.secondName ?? parameter?.firstName
        case nil:
            return false
        @unknown default:
            return false
        }
        guard let returned = reference?.baseName, let first,
              let expected = StandardArrayReduction.symbol(first, in: path, arguments: arguments) else { return false }
        return StandardArrayReduction.symbol(returned, in: path, arguments: arguments) == expected
    }
}
