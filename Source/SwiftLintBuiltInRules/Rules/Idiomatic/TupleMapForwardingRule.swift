import SwiftLintCore

struct TupleMapForwardingRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "tuple_map_forwarding",
        name: "Tuple Map Forwarding",
        description: "Pass the free function to map when a closure forwards each tuple element in order",
        rationale: """
            When mapping an array of tuples, Swift can pass the whole tuple or its elements directly to
            a free function. The analyzer checks the tuple arity, argument order, overload and result type
            before suggesting a function reference. Reordered or repeated elements can change the result.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            func subtract(_ a: Int, _ b: Int) -> Int { a - b }
            func f(_ pairs: [(Int, Int)]) -> [Int] { pairs.map { subtract($0.1, $0.0) } }
            """,
            """
            func first(_ a: Int, _ b: Int) -> Int { a }
            func f(_ triples: [(Int, Int, Int)]) -> [Int] { triples.map { first($0.0, $0.1) } }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func subtract(_ a: Int, _ b: Int) -> Int { a - b }
            func f(_ pairs: [(Int, Int)]) -> [Int] { pairs.map ↓{ subtract($0.0, $0.1) } }
            """,
            """
            func first(_ pair: (Int, Int)) -> Int { pair.0 }
            func f(_ pairs: [(Int, Int)]) -> [Int] { pairs.map ↓{ first($0) } }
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
        let positions = ForwardedFreeFunction.tupleMap.positions(
            in: file, path: path, compilerArguments: compilerArguments
        )
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
