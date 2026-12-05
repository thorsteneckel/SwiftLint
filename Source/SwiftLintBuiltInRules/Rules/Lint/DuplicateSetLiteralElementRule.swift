import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct DuplicateSetLiteralElementRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "duplicate_set_literal_element",
        name: "Duplicate Set Literal Element",
        description: "Each constant in a set literal should contribute a distinct element",
        rationale: """
            A set retains only one copy of each equal element. Repeated literals can conceal a missing value.
            The analyzer checks set literals whose element type resolves to a standard integer, `Bool`, `String`
            or `Character`. It compares decoded text and nonnegative integer literals that fit in `Int`, including
            alternative spellings.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "let values = [1, 1]",
            "let values: Set<Int> = [1, 2]",
            "let values: Set<Double> = [0.0, 0.0]",
            #"func set(_ name: String) -> Set<String> { [name, name, "name"] }"#,
        ]),
        triggeringExamples: #examples([
            "let values: Set<UInt8> = [0b10, 3, ↓0x02]",
            #"let colors: Set<String> = ["blue", "green", ↓"blue"]"#,
            "func flags() -> Set<Bool> { [false, true, ↓false] }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let elementType = types[candidate.element], Self.elementTypes.contains(elementType),
                  types[candidate.literal] == "Swift.Set<\(elementType)>" else { return nil }
            let position = candidate.element.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }

    private static let elementTypes: Set<String> = [
        "Swift.Bool",
        "Swift.Character",
        "Swift.String",
        "Swift.Int",
        "Swift.UInt",
        "Swift.Int8",
        "Swift.Int16",
        "Swift.Int32",
        "Swift.Int64",
        "Swift.Int128",
        "Swift.UInt8",
        "Swift.UInt16",
        "Swift.UInt32",
        "Swift.UInt64",
        "Swift.UInt128",
    ]
}

private extension DuplicateSetLiteralElementRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [(literal: ArrayExprSyntax, element: ExprSyntax)]()

        override func visitPost(_ node: ArrayExprSyntax) {
            guard node.elements.count > 1, !node.hasError else { return }
            var seen = Set<Literal>()
            for element in node.elements {
                if let value = Literal(element.expression), !seen.insert(value).inserted {
                    candidates.append((node, element.expression))
                }
            }
        }
    }

    enum Literal: Hashable {
        case integer(Int)
        case text(String)
        case boolean(Bool)

        init?(_ expression: ExprSyntax) {
            if let value = expression.as(IntegerLiteralExprSyntax.self)?.representedLiteralValue {
                self = .integer(value)
            } else if let value = expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue {
                self = .text(value)
            } else if let literal = expression.as(BooleanLiteralExprSyntax.self) {
                self = .boolean(literal.literal.tokenKind == .keyword(.true))
            } else {
                return nil
            }
        }
    }
}
