import SwiftLintCore

struct DirectForwardedFunctionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "direct_forwarded_function",
        name: "Direct Forwarded Function",
        description: "Pass a free function directly when a closure only forwards its arguments in order",
        rationale: """
            A synchronous closure that forwards its inputs unchanged can use a reference to the same free
            function. The analyzer compares compiler-resolved identities and types in the original and revised
            code for typed bindings and standard array operations. Tuple-element maps have a separate rule.
            Bound methods, autoclosures and isolated or effectful signatures can change when values are
            captured or evaluated.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func twice(_ x: Int) -> Int { x * 2 }; let f: (Int) -> Int = { twice($0 + 1) }",
            "struct Box { func read(_ x: Int) -> Int { x } }; let box = Box(); let f: (Int) -> Int = { box.read($0) }",
        ]),
        triggeringExamples: #examples([
            "func twice(_ x: Int) -> Int { x * 2 }; let f: (Int) -> Int = ↓{ twice($0) }",
            "func twice(_ x: Int) -> Int { x * 2 }; func f(_ a: [Int]) -> [Int] { a.map ↓{ n in twice(n) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let positions = ForwardedFreeFunction.ordinary.positions(
            in: file, path: path, compilerArguments: compilerArguments
        )
        return positions.map {
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: $0))
        }
    }
}
