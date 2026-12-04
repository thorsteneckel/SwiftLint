import SwiftLintCore
import SwiftSyntax

struct ExternalShellCommandRule: AnalyzerRule {
    var configuration = ExternalShellCommandConfiguration()

    private static var exampleSettings: [String: any Sendable] {
        ["external_parameters": [["function": "main.forward(_:)", "parameter": "value"]]]
    }

    static let description = RuleDescription(
        identifier: "external_shell_command",
        name: "External Shell Command",
        description: "Keep external input out of the command string evaluated by a system shell",
        rationale: """
            Identify external inputs by supplying a qualified function and its internal parameter name under
            `external_parameters`. The analyzer follows these values through immutable aliases, Swift string
            concatenation and standard interpolation into Foundation process launches. It recognizes the
            command operand of `-c` on `/bin/sh`, `/bin/bash` and `/bin/zsh`.

            A fixed script can accept separate positional arguments. A guard restricting the input to
            an explicit set of strings also establishes a reviewed command choice.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func forward(_ value: String) throws {
                let shell = URL(fileURLWithPath: "/bin/sh")
                _ = try Process.run(shell, arguments: ["-c", "pwd", "worker", value])
            }
            """.asExample(configuration: Self.exampleSettings),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func forward(_ value: String) throws {
                let shell = URL(fileURLWithPath: "/bin/sh")
                _ = try Process.run(shell, arguments: ["-c", ↓value])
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
        let shells = ["/bin/sh", "/bin/bash", "/bin/zsh"]
        let launches = calls.launches.filter { launch in calls.executablePath(launch).map(shells.contains) == true }
        guard !launches.isEmpty else { return [] }
        let origins = ConfiguredInputOrigins(
            file: file, path: calls.path, arguments: calls.arguments, constants: calls.constants, configured: sources
        )
        return launches.compactMap { launch in
            guard let arguments = calls.argumentList(launch), let command = command(in: arguments, calls: calls),
                  origins.reaches(command, parameters: origins.parameters(in: launch.run)) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: command.positionAfterSkippingLeadingTrivia))
        }
    }

    private func command(in arguments: [ExprSyntax], calls: FoundationProcessCalls) -> ExprSyntax? {
        for (index, argument) in arguments.enumerated() {
            guard let option = calls.string(argument), option.first == "-", option.count > 1 else { return nil }
            let flags = option.dropFirst()
            guard flags.allSatisfy("celux".contains) else { return nil }
            if flags.contains("c") {
                return arguments.dropFirst(index + 1).first
            }
        }
        return nil
    }
}
