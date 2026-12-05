import Foundation
import SwiftLintCore
import SwiftSyntax

struct ExternalProcessArgumentRule: AnalyzerRule {
    var configuration = ExternalProcessArgumentConfiguration()

    private static var exampleSettings: [String: any Sendable] {
        let externalParameters: [[String: String]] = [["function": "main.forward(_:)", "parameter": "value"]]
        let allowedArguments: [[String: any Sendable]] = [["executable": "/usr/bin/printf", "index": 1]]
        return ["external_parameters": externalParameters, "allowed_arguments": allowedArguments]
    }

    static let description = RuleDescription(
        identifier: "external_process_argument",
        name: "External Process Argument",
        description: "Review external input forwarded to a process executable or an unapproved argument",
        rationale: """
            Identify a component's input with `external_parameters` entries containing its qualified
            `function` and internal `parameter` name. The analyzer follows immutable aliases, ordinary
            string concatenation and standard string interpolation into a Foundation process launch.
            An unconditional guard comparing the parameter to an allowed string or a literal list
            narrows it to a reviewed set.

            Register an intentional data argument under `allowed_arguments` with the absolute executable
            path and zero-based argv index. This checks the receiving tool's argument contract, including
            tools that interpret separate arguments as options.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func forward(_ value: String) throws {
                let program = URL(fileURLWithPath: "/usr/bin/printf")
                _ = try Process.run(program, arguments: ["%s", value])
            }
            """.asExample(configuration: Self.exampleSettings),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func forward(_ value: String) throws {
                let program = URL(fileURLWithPath: "/usr/bin/printf")
                _ = try Process.run(program, arguments: [↓value])
            }
            """.asExample(configuration: Self.exampleSettings),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let sources = configuration.externalParameters
        guard !sources.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let calls = FoundationProcessCalls(file: file, arguments: compilerArguments) else { return [] }
        let launches = calls.launches
        guard !launches.isEmpty else { return [] }
        let origins = ConfiguredInputOrigins(
            file: file, path: calls.path, arguments: calls.arguments, constants: calls.constants, configured: sources
        )
        return launches.flatMap { launch -> [StyleViolation] in
            let parameters = origins.parameters(in: launch.run)
            guard !parameters.isEmpty else { return [] }
            var findings = [ExprSyntax]()
            if let program = externalProgram(launch.program, calls: calls, origins: origins, parameters: parameters) {
                findings.append(program)
            }
            if let args = calls.argumentList(launch) {
                let program = calls.executablePath(launch)
                let allowed = configuration.allowedArguments.filter { $0.executable == program }.map(\.index)
                for (index, arg) in args.enumerated() where !allowed.contains(index) {
                    if origins.reaches(arg, parameters: parameters) {
                        findings.append(arg)
                    }
                }
            } else if let args = launch.arguments, origins.reaches(args, parameters: parameters) {
                findings.append(args)
            }
            return findings.map {
                let location = Location(file: file, position: $0.positionAfterSkippingLeadingTrivia)
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location)
            }
        }
    }

    private func externalProgram(
        _ program: ExprSyntax, calls: FoundationProcessCalls, origins: ConfiguredInputOrigins, parameters: Set<Int>
    ) -> ExprSyntax? {
        if origins.reaches(program, parameters: parameters) {
            return program
        }
        guard let url = calls.value(program)?.as(FunctionCallExprSyntax.self), let first = url.arguments.first,
              let label = first.label, ["fileURLWithPath", "filePath"].contains(label.text),
              let target = calls.symbol(label)?.components, target.count == 3, target[1] == "URL",
              ["Foundation", "FoundationEssentials"].contains(target[0]), target[2].hasPrefix("init("),
              origins.reaches(first.expression, parameters: parameters) else { return nil }
        return program
    }
}
