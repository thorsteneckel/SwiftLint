import SwiftLintCore

struct InvalidFormatConversionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invalid_format_conversion",
        name: "Invalid Format Conversion",
        description: "Use a conversion character supported by the Foundation format initializer",
        rationale: """
            Foundation treats an unknown conversion as text and discards the percent sign. The analyzer checks
            literal String(format:) calls, skips percent escapes, and resolves the initializer before reporting.
            Localization keys, runtime formats and format languages used by other APIs are left to their consumers.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"import Foundation; let text = String(format: "%%Y %1$d", 3)"#,
            #"import Foundation; let text = String(format: "%@ %C", "item", UInt16(65))"#,
        ]),
        triggeringExamples: #examples([
            #"import Foundation; let text = String(format: ↓"%Y", 2024)"#,
            #"import Foundation; let text = String(format: ↓"%1$08.2Q", 1.0)"#,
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
            guard let conversion = FoundationFormatString.unknownConversion(in: call.literal),
                  call.resolvesToFoundation(in: file, compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: call.formatPosition),
                reason: "Unknown Foundation format conversion '%\(conversion)'"
            )
        }
    }
}
