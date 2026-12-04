import SwiftLintCore

struct MalformedFormatSpecifierRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "malformed_format_specifier",
        name: "Malformed Format Specifier",
        description: "Complete Foundation format directives and keep their positions and sizes in range",
        rationale: """
            An incomplete directive drops part of a String(format:) literal. Foundation represents numbered
            positions with an Int8, and literal widths and precisions with an Int32. The analyzer checks these
            limits at resolved Foundation initializers. An escaped percent sign consumes no argument.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"import Foundation; let text = String(format: "100%%")"#,
            #"import Foundation; let text = String(format: "%1$08.2f", 3.2)"#,
        ]),
        triggeringExamples: #examples([
            #"import Foundation; let text = String(format: ↓"100%")"#,
            #"import Foundation; let text = String(format: ↓"%.2147483648f", 2.4)"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        return FoundationFormatLiteralCall.candidates(in: file).compactMap { call in
            guard let reason = FoundationFormatString.malformedSpecifier(in: call.literal),
                  call.resolvesToFoundation(in: file, compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: call.formatPosition), reason: reason
            )
        }
    }
}
