import SwiftLintCore
import SwiftSyntax

struct RawQueryFragmentRule: AnalyzerRule {
    var configuration = RawQueryFragmentConfiguration()

    private static var exampleSettings: [String: any Sendable] {
        [
            "fragment_parameters": [["function": "main.read(_:field:)", "parameter": "field"]],
            "allowed_fragments": ["label", "title"],
        ]
    }

    static let description = RuleDescription(
        identifier: "raw_query_fragment",
        name: "Raw Query Fragment",
        description: "Use bindings or reviewed schema choices for external inputs in raw queries",
        rationale: """
            Identify a Swift repository or query builder's filter and sort inputs with `fragment_parameters`.
            Each entry names a qualified `function` and an internal `parameter`. The analyzer follows these inputs
            through immutable aliases and Swift string construction into SQLite's SQL text argument.

            Use a bound parameter for data. When choosing a column or sort direction, map the external value
            to a fixed set of schema-specific fragments. An unconditional guard can also establish a finite
            set of literal choices. Configure `allowed_fragments` to require these choices to belong to the
            project's approved set. Bind calls and fixed query fragments are supported without configuration.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import SQLite3
            func read(_ database: OpaquePointer?, field: String) {
                var statement: OpaquePointer?
                _ = sqlite3_prepare_v2(database, "SELECT ?", -1, &statement, nil)
                _ = sqlite3_bind_text(statement, 1, field, -1, nil)
            }
            """.asExample(configuration: Self.exampleSettings, testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import SQLite3
            func read(_ database: OpaquePointer?, field: String) {
                var statement: OpaquePointer?
                let query = "SELECT ? AS label ORDER BY " + field
                _ = sqlite3_prepare_v2(database, ↓query, -1, &statement, nil)
            }
            """.asExample(configuration: Self.exampleSettings, testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let parameters = configuration.fragmentParameters
        guard !parameters.isEmpty, let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let choices = configuration.allowedFragments
        let origins = ConfiguredInputOrigins(
            file: file, path: path, arguments: compilerArguments, constants: visitor.constants,
            configured: parameters, allowedLiterals: choices.isEmpty ? nil : choices
        )
        return visitor.candidates.compactMap { call, name in
            guard let target = ResolvedSymbolPath(at: name, in: path, compilerArguments: compilerArguments),
                  target.components.first == "SQLite3", target.preciseIdentifier == "c:@F@" + name.text,
                  let sql = call.arguments.dropFirst().first?.expression,
                  origins.reaches(sql, parameters: origins.parameters(in: call)) else { return nil }
            let location = Location(file: file, position: sql.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var candidates = [(FunctionCallExprSyntax, TokenSyntax)]()
        private static let readers = ["sqlite3_prepare", "sqlite3_prepare_v2", "sqlite3_prepare_v3", "sqlite3_exec"]

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let token = node.calledExpression.lastToken(viewMode: .sourceAccurate),
                  Self.readers.contains(token.text) else { return }
            candidates.append((node, token))
        }
    }
}
