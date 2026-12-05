import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct ForwardedLogSourceLocationRule: AnalyzerRule {
    var configuration = ForwardedLogSourceLocationConfiguration()

    private static let exampleConfig = [
        "forwarding_wrappers": ["main.warn(_:)"],
        "logging_functions": ["main.emit(_:file:line:)"],
    ]

    static let description = RuleDescription(
        identifier: "forwarded_log_source_location",
        name: "Forwarded Log Source Location",
        description: "Preserve the application caller's source location through this logging wrapper",
        rationale: """
            List the wrappers that promise to identify their caller in `forwarding_wrappers` and their
            logging functions in `logging_functions`. Each list accepts qualified Swift declaration paths
            or exact compiler USRs. The analyzer reads the actual callee's file and line defaults.

            A default such as `#fileID` or `#line` captures the call to the logging function inside the wrapper.
            Capture the location in the wrapper's default arguments and forward those parameters. Leave
            wrappers that intentionally identify their own implementation outside the configured list.
            """,
        kind: .lint,
        nonTriggeringExamples: [
            """
            func emit(_ message: String, file: String = #fileID, line: UInt = #line) {}
            func warn(_ message: String) { print(message) }
            """.asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            """
            func emit(_ message: String, file: String = #fileID, line: UInt = #line) {}
            func warn(_ message: String) { ↓emit(message) }
            """.asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let wrappers = configuration.forwardingWrappers
        let loggers = configuration.loggingFunctions
        guard wrappers.isNotEmpty, loggers.isNotEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        var owners = [AbsolutePosition: Bool]()
        return visitor.calls.compactMap { call, name, function in
            let key = function.name.positionAfterSkippingLeadingTrivia
            if owners[key] == nil {
                let owner = ResolvedSymbolPath(at: function.name, in: path, compilerArguments: compilerArguments)
                owners[key] = owner.map { Self.matches($0, in: wrappers) } == true
            }
            guard owners[key] == true,
                  let callee = ResolvedSymbolPath(at: name, in: path, compilerArguments: compilerArguments),
                  Self.matches(callee, in: loggers), let declaration = callee.declarationText,
                  let signature = Parser.parse(source: declaration + " {}").statements.onlyElement?.item
                    .as(FunctionDeclSyntax.self)?.signature else { return nil }
            let lost = signature.parameterClause.parameters.compactMap { parameter -> String? in
                let label = parameter.firstName.text
                guard let expected = parameter.defaultValue?.value.trimmedDescription,
                      Self.isLocation(expected, for: label) else { return nil }
                guard let actual = call.arguments.first(where: { $0.label?.text == label }) else { return label }
                var seen = Set<Int>()
                guard let value = visitor.constants.value(of: actual.expression, in: path,
                                                          arguments: compilerArguments, visited: &seen),
                      Self.isLocation(value.trimmedDescription, for: label),
                      let body = function.body, value.position >= body.position, value.endPosition <= body.endPosition
                else { return nil }
                return label
            }
            guard lost.isNotEmpty else { return nil }
            let fields = lost.joined(separator: " and ")
            let reason = "This log captures the wrapper's \(fields). Capture and forward the caller's \(fields)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }

    private static func matches(_ symbol: ResolvedSymbolPath, in names: Set<String>) -> Bool {
        names.contains(symbol.preciseIdentifier) || names.contains(symbol.components.joined(separator: "."))
    }

    private static func isLocation(_ expression: String, for label: String) -> Bool {
        switch label {
        case "file", "fileID", "filePath": ["#fileID", "#file", "#filePath"].contains(expression)
        case "line": expression == "#line"
        default: false
        }
    }

    private final class Visitor: SyntaxVisitor {
        var constants = FileLocalConstants()
        var calls = [(FunctionCallExprSyntax, TokenSyntax, FunctionDeclSyntax)]()

        override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let token = node.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName ??
                node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName else { return }
            var ancestor = node.parent
            while let next = ancestor {
                if next.is(ClosureExprSyntax.self) {
                    return
                }
                if let function = next.as(FunctionDeclSyntax.self) {
                    if let body = function.body, node.position >= body.position, node.endPosition <= body.endPosition {
                        calls.append((node, token, function))
                    }
                    return
                }
                ancestor = next.parent
            }
        }
    }
}
