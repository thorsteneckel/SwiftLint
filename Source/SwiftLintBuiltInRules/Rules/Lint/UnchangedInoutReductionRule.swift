import Foundation
import SwiftLintCore
import SwiftSyntax

struct UnchangedInoutReductionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "unchanged_inout_reduction",
        name: "Unchanged Inout Reduction",
        description: "A reduce(into:) closure must update the accumulator to change the result",
        rationale: """
            An empty closure or a calculation whose result is discarded leaves the initial value unchanged.
            For a standard array, the analyzer verifies the reduce(into:) method and the seed's value type.
            It checks empty bodies and simple discarded operations on the two integer parameters. Mutating
            methods, inout helpers and reference accumulators can change state independently.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) -> Int { return a.reduce(into: 0) { total, n in total += n } }",
            "func f(_ a: [Int]) -> [Int] { return a.reduce(into: []) { $0.append($1) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) -> Int { return a.↓reduce(into: 0) { _, _ in } }",
            "func f(_ a: [Int]) -> Int { return a.↓reduce(into: 0) { total, n in _ = total + n } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: file.path, ruleID: Self.identifier).print()
            return []
        }
        let locations = StandardArrayReduction.positions(
            in: file, seedLabel: "into", compilerArguments: compilerArguments, matching: Self.leavesSeedUnchanged
        )
        return locations.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }

    private static let integerTypes = Set(["Int", "UInt"].flatMap { prefix in
        ["", "8", "16", "32", "64", "128"].map { "Swift.\(prefix)\($0)" }
    })

    private static func leavesSeedUnchanged(_ closure: ClosureExprSyntax, path: URL, arguments: [String]) -> Bool {
        guard closure.tokens(viewMode: .sourceAccurate).allSatisfy({
            !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
        }) else { return false }
        if closure.statements.isEmpty {
            return true
        }
        guard let item = closure.statements.onlyElement?.item else { return false }
        if let statement = item.as(ReturnStmtSyntax.self) {
            return statement.expression == nil
        }
        guard let sequence = item.as(SequenceExprSyntax.self) else { return false }
        var elements = Array(sequence.elements)[...]
        if elements.first?.is(DiscardAssignmentExprSyntax.self) == true,
           elements.dropFirst().first?.is(AssignmentExprSyntax.self) == true {
            elements = elements.dropFirst(2)
        }
        guard elements.count == 3, let first = elements.first?.as(DeclReferenceExprSyntax.self),
              let last = elements.last?.as(DeclReferenceExprSyntax.self),
              let operation = elements.dropFirst().first?.as(BinaryOperatorExprSyntax.self)?.operator,
              ["+", "-", "*", "&+", "&-", "&*", "|", "^", "&"].contains(operation.text),
              operation.refersToStandardLibrarySymbol(
                  named: operation.text + "(_:_:)", in: path, compilerArguments: arguments
              )
        else { return false }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: arguments)
        guard let integer = types[first], integerTypes.contains(integer), types[last] == integer else { return false }
        return usesBothParameters([first, last], of: closure, path: path, arguments: arguments)
    }

    private static func usesBothParameters(
        _ operands: [DeclReferenceExprSyntax], of closure: ClosureExprSyntax, path: URL, arguments: [String]
    ) -> Bool {
        if closure.signature == nil {
            return Set(operands.map(\.baseName.text)) == ["$0", "$1"]
        }
        guard let parameters = closure.signature?.parameterClause else { return false }
        let names: [TokenSyntax]
        switch parameters {
        case let .simpleInput(list): names = list.map(\.name)
        case let .parameterClause(clause): names = clause.parameters.map { $0.secondName ?? $0.firstName }
        @unknown default: return false
        }
        let expected = names.compactMap { StandardArrayReduction.symbol($0, in: path, arguments: arguments) }
        let references = operands.compactMap {
            StandardArrayReduction.symbol($0.baseName, in: path, arguments: arguments)
        }
        return expected.count == 2 && references.count == 2 && Set(expected) == Set(references)
    }
}
