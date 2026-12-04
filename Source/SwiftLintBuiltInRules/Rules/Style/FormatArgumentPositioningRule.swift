import SwiftLintCore

struct FormatArgumentPositioningRule: AnalyzerRule {
    var configuration = FormatArgumentPositioningConfiguration()

    static let description = RuleDescription(
        identifier: "format_argument_positioning",
        name: "Format Argument Positioning",
        description: "Use consistent argument positions in literal Foundation format directives",
        rationale: """
            The default style, consistent, allows numbered or sequential slots and reports mixing them in a format.
            Choose numbered to require explicit positions or sequential to prefer implicit positions. The sequential
            style preserves numbered formats that reorder, skip or reuse arguments. Width and precision stars are
            argument slots. Percent escapes are text. Localization resources are outside the scope of this rule.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            #"import Foundation; let text = String(format: "%1$d %1$d", 3)"#,
            #"import Foundation; let text = String(format: "%*.*f %%", 4, 2, 1.0)"#,
        ]),
        triggeringExamples: #examples([
            #"import Foundation; let text = String(format: ↓"%1$d %d", 2, 3)"#,
            #"import Foundation; let text = String(format: ↓"%2$*f", 4, 1.0)"#,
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
            guard let layout = FoundationFormatString.argumentLayout(in: call.literal),
                  let reason = reason(for: layout),
                  call.resolvesToFoundation(in: file, compilerArguments: compilerArguments) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: call.formatPosition), reason: reason
            )
        }
    }

    private func reason(for layout: FoundationFormatString.ArgumentLayout) -> String? {
        switch (layout.positioning, configuration.style) {
        case (.mixed, _): "Use one positioning style for values, width and precision throughout the format"
        case (.sequential, .numbered): "Use explicit argument positions throughout the format"
        case (.numbered, .sequential) where layout.positionsAreSequential: "Use sequential argument positions"
        default: nil
        }
    }
}
