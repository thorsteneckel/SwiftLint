import Foundation
import SwiftLintCore
import SwiftSyntax

struct RestrictedProcessLaunchRule: AnalyzerRule {
    var configuration = RestrictedProcessLaunchConfiguration()

    static let description = RuleDescription(
        identifier: "restricted_process_launch",
        name: "Restricted Process Launch",
        description: "Start a Foundation process through the execution layer approved for this target",
        rationale: """
            Enable this policy in the analyzer configuration for a target that restricts process execution.
            In a shared configuration, list the checked compiler module names in `consumer_modules`; an empty
            list checks the analyzed sources selected for the invocation. A Foundation import, executable URL
            or stored method reference by itself does not launch a process.

            The compiler identifies calls to Foundation.Process.run and the legacy Process.launch APIs. List
            precise function or method USRs under `allowed_callers` for execution adapters that may invoke them.
            Another low-level execution API can be registered by its exact callee USR in `launch_wrappers`.
            `allowed_executables` exempts an exact absolute path when the analyzer can verify the program in a
            direct Foundation run call. Dynamic paths, calls through arbitrary function values, and opaque
            wrapper implementations have no statically verified path exemption. The rule executes no command.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc prepare(_ process: Process) { let start = process.run; _ = start }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nfunc start(_ process: Process) throws { try process.↓run() }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard checksModule(in: compilerArguments) else { return [] }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.inspectWrappers = !configuration.launchWrappers.isEmpty
        visitor.walk(file.syntaxTree)
        guard !visitor.calls.isEmpty else { return [] }
        lazy var executables = knownExecutables(in: file, arguments: compilerArguments)
        lazy var types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.calls.compactMap { call, name -> StyleViolation? in
            guard let symbol = ResolvedSymbolPath(at: name, in: path, compilerArguments: compilerArguments)
            else { return nil }
            if !Self.isLaunch(call, symbol: symbol) {
                guard configuration.launchWrappers.contains(symbol.preciseIdentifier), let result = types[call],
                      !result.contains(" -> ") else { return nil }
            }
            if let executable = executables[call.positionAfterSkippingLeadingTrivia],
               configuration.allowedExecutables.contains(where: { $0.utf8.elementsEqual(executable.utf8) }) {
                return nil
            }
            if !configuration.allowedCallers.isEmpty, let caller = Self.caller(of: call),
               let owner = ResolvedSymbolPath(at: caller, in: path, compilerArguments: compilerArguments),
               configuration.allowedCallers.contains(owner.preciseIdentifier) {
                return nil
            }
            let reason = "Review the call to `" + symbol.components.joined(separator: ".") + "` in this target"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private extension RestrictedProcessLaunchRule {
    func knownExecutables(in file: SwiftLintFile, arguments: [String]) -> [AbsolutePosition: String] {
        guard !configuration.allowedExecutables.isEmpty,
              let lookup = FoundationProcessCalls(file: file, arguments: arguments) else { return [:] }
        var paths = [AbsolutePosition: String]()
        for launch in lookup.launches {
            paths[launch.run.positionAfterSkippingLeadingTrivia] = lookup.executablePath(launch)
        }
        return paths
    }

    func checksModule(in arguments: [String]) -> Bool {
        guard !configuration.consumerModules.isEmpty else { return true }
        guard let index = arguments.lastIndex(of: "-module-name"), let module = arguments.dropFirst(index + 1).first
        else { return false }
        return configuration.consumerModules.contains(module)
    }

    static func isLaunch(_ call: FunctionCallExprSyntax, symbol: ResolvedSymbolPath) -> Bool {
        guard symbol.components.dropLast().elementsEqual(["Foundation", "Process"]) else { return false }
        switch symbol.components.last {
        case "run()", "launch()":
            return call.arguments.isEmpty && call.trailingClosure == nil
        case "run(_:arguments:terminationHandler:)", "launchedProcess(launchPath:arguments:)":
            return call.arguments.count >= 2
        default: return false
        }
    }

    static func caller(of call: FunctionCallExprSyntax) -> TokenSyntax? {
        for node in sequence(first: Syntax(call), next: \.parent) {
            if let function = node.as(FunctionDeclSyntax.self) {
                return function.name
            }
            if let initializer = node.as(InitializerDeclSyntax.self) {
                return initializer.initKeyword
            }
            if node.is(AccessorDeclSyntax.self) || node.is(ClosureExprSyntax.self) {
                return nil
            }
        }
        return nil
    }

    final class Visitor: SyntaxVisitor {
        var inspectWrappers = false
        var calls = [(FunctionCallExprSyntax, TokenSyntax)]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            let member = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName
            let reference = member ?? node.calledExpression.as(DeclReferenceExprSyntax.self)
            guard let token = reference?.baseName,
                  inspectWrappers || ["run", "launch", "launchedProcess"].contains(token.text) else { return }
            calls.append((node, token))
        }
    }
}
