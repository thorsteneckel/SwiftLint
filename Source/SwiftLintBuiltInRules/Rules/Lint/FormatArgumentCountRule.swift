import SwiftLintCore

struct FormatArgumentCountRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "format_argument_count",
        name: "Format Argument Count",
        description: "Supply the number of arguments consumed by a literal Foundation format string",
        rationale: """
            Foundation's String(format:) initializer accepts variadic arguments and arrays without checking their
            count against the format. A dynamic width or precision consumes its own argument. Numbered positions can
            reuse an argument. The analyzer checks calls with a literal format and a visible argument list, and skips
            unsupported directives and formats that mix numbered and sequential positions.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"import Foundation; let text = String(format: "%1$d %1$d", 4)"#,
            #"import Foundation; let text = String(format: "100%%")"#,
        ]),
        triggeringExamples: #examples([
            #"import Foundation; let text = ↓String(format: "%*.*f", 4, 1)"#,
            #"import Foundation; let text: String = .↓init(format: "%d", arguments: [1, 2])"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        return FoundationFormatCall.candidates(in: file).compactMap { call in
            let required = call.format.arguments.map(\.position).max() ?? 0
            guard required != call.values.count,
                  call.initializer.resolvesToFoundation(in: file, compilerArguments: compilerArguments)
            else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: call.initializer.calleePosition),
                reason: "The format requires \(required) arguments, but this call supplies \(call.values.count)"
            )
        }
    }
}
