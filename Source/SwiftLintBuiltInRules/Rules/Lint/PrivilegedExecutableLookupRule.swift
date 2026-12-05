import Foundation
import SwiftLintCore
import SwiftSyntax

struct PrivilegedExecutableLookupRule: AnalyzerRule {
    var configuration = PrivilegedExecutableLookupConfiguration()

    static let description = RuleDescription(
        identifier: "privileged_executable_lookup",
        name: "Privileged Executable Lookup",
        description: "Use a controlled executable path in a privileged operation",
        rationale: """
            Configure `privileged_modules` for privileged targets or `privileged_functions` for individual
            qualified operations. The rule checks an executable basename passed to POSIX `execvp` or
            `posix_spawnp` and to `/usr/bin/env` through Foundation with the inherited search path.
            An ordinary developer CLI can keep its own tool-discovery policy.

            Paths with a slash bypass the PATH search. An explicit child environment or PATH assignment
            is a separate configuration decision.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let functions = configuration.privilegedFunctions
        let modules = configuration.privilegedModules
        guard !functions.isEmpty || !modules.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let processes = FoundationProcessCalls(file: file, arguments: compilerArguments) else { return [] }
        let module = compilerArguments.lastIndex(of: "-module-name").flatMap { index in
            compilerArguments.dropFirst(index + 1).first
        }
        func inScope(_ call: FunctionCallExprSyntax) -> Bool {
            if let module, modules.contains(module) {
                return true
            }
            var ancestor = Syntax(call).parent
            while let node = ancestor {
                if let function = node.as(FunctionDeclSyntax.self) {
                    guard let owner = processes.symbol(function.name)?.components else { return false }
                    return functions.contains(owner.joined(separator: "."))
                }
                ancestor = node.parent
            }
            return false
        }
        let visitor = POSIXCalls(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        var commands = visitor.candidates.compactMap { candidate -> ExprSyntax? in
            guard inScope(candidate.call), let command = processes.string(candidate.command), Self.isBasename(command),
                  let symbol = ResolvedSymbolPath(at: candidate.name, in: path,
                                                  compilerArguments: compilerArguments, requiringSystem: true),
                  symbol.preciseIdentifier == "c:@F@" + candidate.name.text else { return nil }
            return candidate.command
        }
        commands += processes.launches.compactMap { launch in
            guard inScope(launch.run), processes.usesInheritedEnvironment(launch),
                  processes.executablePath(launch) == "/usr/bin/env", let args = processes.argumentList(launch)
            else { return nil }
            return Self.environmentCommand(args, value: processes.string)
        }
        return commands.sorted { $0.position < $1.position }.map {
            let location = Location(file: file, position: $0.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private static func isBasename(_ text: String) -> Bool {
        !text.isEmpty && !text.contains("/") && !text.contains("\0") && text != "." && text != ".."
    }

    private static func environmentCommand(_ args: [ExprSyntax], value: (ExprSyntax?) -> String?) -> ExprSyntax? {
        var index = 0
        var optionsEnded = false
        while index < args.count {
            let argument = args[index]
            guard let word = value(argument) else { return nil }
            index += 1
            if !optionsEnded, word == "--" {
                optionsEnded = true
            } else if !optionsEnded, word == "-u" {
                guard index < args.count, let key = value(args[index]), key != "PATH" else { return nil }
                index += 1
            } else if !optionsEnded, word.hasPrefix("-") {
                return nil
            } else if let equals = word.firstIndex(of: "=") {
                guard word[..<equals] != "PATH" else { return nil }
                optionsEnded = true
            } else {
                return isBasename(word) ? argument : nil
            }
        }
        return nil
    }

    private final class POSIXCalls: SyntaxVisitor {
        var candidates = [(call: FunctionCallExprSyntax, name: TokenSyntax, command: ExprSyntax)]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let name = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return }
            if name.text == "execvp", node.arguments.count == 2, let first = node.arguments.first {
                candidates.append((node, name, first.expression))
            } else if name.text == "posix_spawnp", node.arguments.count == 6,
                      let second = node.arguments.dropFirst().first {
                candidates.append((node, name, second.expression))
            }
        }
    }
}
