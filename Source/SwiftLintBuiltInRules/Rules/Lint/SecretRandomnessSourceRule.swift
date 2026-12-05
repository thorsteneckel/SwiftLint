import SwiftLintCore
import SwiftSyntax

struct SecretRandomnessSourceRule: AnalyzerRule {
    var configuration = SecretRandomnessSourceConfiguration()

    static let description = RuleDescription(
        identifier: "secret_randomness_source",
        name: "Secret Randomness Source",
        description: "Use a reviewed random source and check Security's result before consuming secret material",
        rationale: """
            Mark secret-consuming API arguments as one-based position, a vertical bar, and compiler USR in
            secret_inputs. CryptoKit's SymmetricKey(data:) is recognized directly. For the target platform,
            record reviewed generator types in approved_generator_types and simulation generators in
            deterministic_generator_types using fully qualified type names. An unreviewed generator requests
            review when an integer draw reaches a secret input. SecRandomCopyBytes requires a checked success
            status before its output buffer is consumed. Random draws used only by tests, games and
            simulations have no secret consumer.

            This profile treats `observe(_:)` in module `main` as a secret input, identifies `Simulation` as
            deterministic, and records the system generator as reviewed for this target. Replace each symbol
            with the declaration used by the target. For a registered input, use its SourceKit USR (`key.usr`).

            ```yaml
            analyzer_rules:
              - secret_randomness_source
            secret_randomness_source:
              secret_inputs:
                - '1|s:4main7observeyys5UInt8VF'
              deterministic_generator_types:
                - 'main.Simulation'
              approved_generator_types:
                - 'Swift.SystemRandomNumberGenerator'
            ```
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func roll() -> Int { Int.random(in: 1...6) }",
        ]),
        triggeringExamples: #examples([
            """
            func observe(_ value: UInt8) {}
            func sample() { observe(↓UInt8.random(in: 0...10)) }
            """.asExample(configuration: ["secret_inputs": ["1|s:4main7observeyys5UInt8VF"]]),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Inputs(viewMode: .sourceAccurate)
        guard let tree = file.foldedSyntaxTree else { return [] }
        finder.walk(tree)
        guard finder.hasDraw, !finder.calls.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = SecretRandomnessSymbols(path: path, arguments: compilerArguments, constants: finder.constants,
                                              types: types, configuration: configuration)
        let registered = Dictionary(grouping: configuration.secretInputs.compactMap(ConfiguredCallInput.init),
                                    by: \.usr).mapValues { Set($0.map(\.position)) }
        var seen = Set<AbsolutePosition>()
        return finder.calls.flatMap { call -> [StyleViolation] in
            let inputs = symbols.secretInputs(of: call, registered: registered)
            return inputs.flatMap { root in
                symbols.findings(in: root).compactMap { position, reason in
                    guard seen.insert(position).inserted else { return nil }
                    return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                          location: Location(file: file, position: position), reason: reason)
                }
            }
        }
    }

    private final class Inputs: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [FunctionCallExprSyntax]()
        var hasDraw = false

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let name = node.calledExpression.lastToken(viewMode: .sourceAccurate)?.text
            if ["SecRandomCopyBytes", "random", "next"].contains(name) {
                hasDraw = true
            }
            if !node.arguments.isEmpty {
                calls.append(node)
            }
        }
    }
}
