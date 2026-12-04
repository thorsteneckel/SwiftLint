import SwiftLintCore
import SwiftSyntax

struct BusinessProcessEnvironmentRule: AnalyzerRule {
    var configuration = ProcessBoundaryConfiguration<Self>()

    static let description = RuleDescription(
        identifier: "business_process_environment",
        name: "Business Process Environment",
        description: "Read the process environment at the application boundary and pass configuration to its consumers",
        rationale: """
            Reading process state inside business logic makes its behavior depend on how the process was started.
            Read the necessary values in a command entry point or configuration adapter and pass them explicitly.

            The analyzer checks Foundation's `ProcessInfo.environment` and direct system `getenv` calls.
            Set `consumer_modules` to the Swift module names of the business targets you want to check.
            Leave configuration adapters, tools and test targets outside that list. With an empty list the rule
            checks the files where it is enabled. It skips `main.swift` and an `@main` type's static entry method.
            Diagnostics identify only the API and omit environment keys and values.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "func setting(_ environment: [String: String]) -> String? { environment[\"SETTING\"] }",
            "struct Settings { let environment: String }; func read(_ s: Settings) -> String { s.environment }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet settings = ProcessInfo.processInfo.↓environment",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard configuration.applies(to: path, compilerArguments: compilerArguments) else { return [] }
        let visitor = EnvironmentVisitor(functionNames: ["getenv"])
        visitor.walk(file.syntaxTree)
        return visitor.references.compactMap { token in
            if token.text == "environment" {
                let symbol = ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments)
                guard let components = symbol?.components, components.count == 3,
                      ["Foundation", "FoundationEssentials"].contains(components[0]),
                      components[1] == "ProcessInfo", components[2] == "environment" else { return nil }
            } else if !token.refersToSystemCFunction(in: path, compilerArguments: compilerArguments) {
                return nil
            }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: token.positionAfterSkippingLeadingTrivia))
        }
    }
}

private final class EnvironmentVisitor: ProcessBoundaryVisitor {
    override func visitPost(_ node: DeclReferenceExprSyntax) {
        if node.baseName.text == "environment" {
            references.append(node.baseName)
        }
    }
}
