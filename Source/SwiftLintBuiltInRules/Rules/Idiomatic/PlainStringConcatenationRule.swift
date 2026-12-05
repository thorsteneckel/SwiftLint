import Foundation
import SwiftLintCore
import SwiftSyntax

struct PlainStringConcatenationRule: AnalyzerRule {
    var configuration = PlainStringConcatenationConfiguration()

    static let description = RuleDescription(
        identifier: "plain_string_concatenation",
        name: "Plain String Concatenation",
        description: "Use ordinary String interpolation for this concatenation of text and values",
        rationale: """
            Prefer interpolation when Swift's String addition builds ordinary text for console output,
            assertion messages or SwiftUI.Text(verbatim:). Projects can also identify ordinary String-returning
            functions with plain_text_functions. Verify the selected output API, the operand types and the
            actual interpolation overload. Preserve localization, logging privacy and formatted values.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func output(_ name: String) { print(name) }",
            #"func output(_ name: String) { print("Hello \(name)") }"#,
            #"func unknown(_ name: String) -> String { "Hello " + name }"#,
        ]),
        triggeringExamples: #examples([
            #"func output(_ name: String) { print("Hello " ↓+ name) }"#,
            #"func output(_ count: Int) { precondition(count >= 0, "Count " ↓+ String(count)) }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let visitor = Visitor(checkReturns: !configuration.plainTextFunctions.isEmpty)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let context = PlainTextContext(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let position = candidate.verify(
                in: context, bytes: bytes, functions: configuration.plainTextFunctions, inputs: visitor.inputs
            )
            else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severityConfiguration.severity,
                location: Location(file: file, position: position)
            )
        }
    }

    private final class Visitor: SyntaxVisitor {
        let checkReturns: Bool
        var inputs = PlainTextInputs()
        var candidates = [PlainTextCandidate]()

        init(checkReturns: Bool) {
            self.checkReturns = checkReturns
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: FunctionParameterSyntax) {
            inputs.record(node)
        }

        override func visitPost(_ node: VariableDeclSyntax) { inputs.record(node) }

        override func visitPost(_ node: InfixOperatorExprSyntax) {
            guard node.operator.as(BinaryOperatorExprSyntax.self)?.operator.text == "+",
                  let output = PlainTextOutput(node, checkReturns: checkReturns) else { return }
            candidates.append(PlainTextCandidate(operation: node, output: output))
        }
    }
}

private struct PlainTextCandidate {
    let operation: InfixOperatorExprSyntax
    let output: PlainTextOutput

    func verify(
        in context: PlainTextContext, bytes: [UInt8], functions: Set<String>, inputs: PlainTextInputs
    ) -> AbsolutePosition? {
        guard context.types[operation] == "Swift.String",
              let sink = output.symbol(in: context, functions: functions),
              let interpolation = PlainTextInterpolation(operation, context: context, inputs: inputs)
        else { return nil }
        let start = operation.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = operation.endPositionBeforeTrailingTrivia.utf8Offset
        func source(_ text: String) -> String? {
            String(bytes: bytes[..<start] + text.utf8 + bytes[end...], encoding: .utf8)
        }
        let literal = interpolation.text
        guard let changed = source(literal),
              context.path.withTypeCheckedBuffer(contents: changed, compilerArguments: context.arguments, check: {
                  let updated = PlainTextContext(path: $0, arguments: $1)
                  let shift = output.token.positionAfterSkippingLeadingTrivia.utf8Offset >= end
                      ? literal.utf8.count - (end - start) : 0
                  return updated.types[start..<(start + literal.utf8.count)] == "Swift.String" &&
                      output.symbol(in: updated, functions: functions, shift: shift) == sink &&
                      interpolation.matches(in: updated, start: start, requireAppends: false)
              }) else { return nil }

        // SourceKit exposes implicit appendInterpolation calls at the opening parentheses in an assignment.
        var name = "_swiftlintPlainText"
        let identifiers = interpolation.segments.map { $0.name.trimmingCharacters(in: CharacterSet(charactersIn: "`")) }
        while identifiers.contains(name) {
            name += "_"
        }
        let setup = "({ () -> Swift.String in var " + name + ": Swift.String = \"\"; " + name + " = "
        guard let proof = source(setup + literal + "; return " + name + " }())"),
              context.path.withTypeCheckedBuffer(contents: proof, compilerArguments: context.arguments, check: {
                  interpolation.matches(in: PlainTextContext(path: $0, arguments: $1),
                                        start: start + setup.utf8.count, requireAppends: true)
              }) else { return nil }
        return interpolation.firstOperator
    }
}
