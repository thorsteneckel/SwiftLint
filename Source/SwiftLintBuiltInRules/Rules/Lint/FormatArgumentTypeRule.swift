import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct FormatArgumentTypeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "format_argument_type",
        name: "Format Argument Type",
        description: "Pass a CVarArg type compatible with each directive in a literal Foundation format",
        rationale: """
            Foundation reads each variadic slot according to the conversion and length in its format string. Width
            and precision stars read a promoted C int. The analyzer resolves the initializer and argument types,
            including numbered and reused slots. It checks integer widths when the compiler target establishes them.
            Dynamic formats, argument arrays of unknown contents, and unresolved types are skipped.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"import Foundation; let text = String(format: "%@ %.2f", "item", 1.0)"#,
            #"import Foundation; let text = String(format: "%lld", Int64(1))"#,
        ]),
        triggeringExamples: #examples([
            #"import Foundation; let text = String(format: "%@", ↓42)"#,
            #"import Foundation; let text = String(format: "%*f", arguments: [↓"width", 2.5])"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let calls = FoundationFormatCall.candidates(in: file).filter { !$0.format.arguments.isEmpty }
        guard !calls.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let abi = FoundationFormatArgumentTypes(compilerArguments: compilerArguments)
        return calls.flatMap { call -> [StyleViolation] in
            var reported = Set<Int>()
            let findings = call.format.arguments.compactMap { argument -> StyleViolation? in
                let index = argument.position - 1
                guard !reported.contains(index), call.values.indices.contains(index) else { return nil }
                let expression = call.values[index]
                let type = types[expression] ?? constructorType(expression, file: file, arguments: compilerArguments)
                guard let type, abi.isIncompatible(type, with: argument) else { return nil }
                reported.insert(index)
                let directive = argument.conversion == "*" ? "dynamic width or precision" :
                    "%\(argument.length)\(argument.conversion)"
                return StyleViolation(
                    ruleDescription: Self.description, severity: configuration.severity,
                    location: Location(file: file, position: expression.positionAfterSkippingLeadingTrivia),
                    reason: "Argument \(argument.position) of type \(type) is incompatible with \(directive)"
                )
            }
            guard !findings.isEmpty,
                  call.initializer.resolvesToFoundation(in: file, compilerArguments: compilerArguments)
            else { return [] }
            return findings
        }
    }

    // SourceKit can fold a literal constructor and report only the type of the enclosed literal.
    private func constructorType(_ expression: ExprSyntax, file: SwiftLintFile, arguments: [String]) -> String? {
        guard let path = file.path, let call = expression.as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return nil }
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: arguments
        )
        guard let symbol = try? request.sendIfNotDisabled(), symbol["key.is_system"]?.isEqualTo(true) == true,
              let module = symbol["key.modulename"] as? String,
              ["Swift", "Foundation", "CoreFoundation"].contains(module),
              let kind = symbol["key.kind"] as? String, ["source.lang.swift.ref.struct", "source.lang.swift.ref.class"]
                .contains(kind), symbol["key.typename"] as? String == name.text + ".Type" else { return nil }
        return module + "." + name.text
    }
}
