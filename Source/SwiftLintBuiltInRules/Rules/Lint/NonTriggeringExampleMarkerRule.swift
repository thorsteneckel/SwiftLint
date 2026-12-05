import SwiftParser
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct NonTriggeringExampleMarkerRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "non_triggering_example_marker",
        name: "Non-Triggering Example Marker",
        description: "Non-triggering SwiftLint rule examples should omit violation markers from the example's code",
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"SwiftLintCore.RuleDescription(nonTriggeringExamples: #examples(["let value = 1"]))"#,
            #"SwiftLintCore.RuleDescription(triggeringExamples: #examples(["let \u{2193}value = 1"]))"#,
            #"SwiftLintCore.RuleDescription(nonTriggeringExamples: #examples(["// \u{2193} here"]))"#,
            #"SwiftLintCore.RuleDescription(nonTriggeringExamples: #examples(["print(\"\u{2193}\")"]))"#,
            #"Other.RuleDescription(nonTriggeringExamples: #examples(["let \u{2193}value = 1"]))"#,
        ]),
        triggeringExamples: #examples([
            #"SwiftLintCore.RuleDescription(nonTriggeringExamples: #examples([↓"let \u{2193}value = 1"]))"#,
            #"SwiftLintCore.RuleDescription(nonTriggeringExamples: [Example(code: ↓"\u{2193}call()")])"#,
        ])
    )
}

private extension NonTriggeringExampleMarkerRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private var importsSwiftLint = false
        private var shadowsRuleDescription = false

        override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
            importsSwiftLint = node.statements.contains {
                $0.item.as(ImportDeclSyntax.self)?.path.first.map { swiftLintModules.contains($0.name.text) } == true
            }
            shadowsRuleDescription = node.statements.contains {
                $0.item.asProtocol((any NamedDeclSyntax).self)?.name.text == "RuleDescription"
            }
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard let argument = node.arguments.first(where: { $0.label?.text == "nonTriggeringExamples" }),
                  isRuleDescription(node), let examples = exampleArray(argument.expression) else {
                return .visitChildren
            }
            for example in examples.elements {
                guard let literal = exampleCode(example.expression), let code = literal.representedLiteralValue,
                      code.contains("↓") else { continue }
                let finder = ExampleMarkerFinder(viewMode: .sourceAccurate)
                finder.walk(Parser.parse(source: code))
                if finder.foundMarker {
                    violations.append(literal.positionAfterSkippingLeadingTrivia)
                }
            }
            return .visitChildren
        }

        private func isRuleDescription(_ call: FunctionCallExprSyntax) -> Bool {
            if let member = call.calledExpression.as(MemberAccessExprSyntax.self) {
                return member.declName.baseName.text == "RuleDescription" &&
                    member.base.map { swiftLintModules.contains($0.trimmedDescription) } == true
            }
            guard call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text == "RuleDescription",
                  !shadowsRuleDescription else { return false }
            return importsSwiftLint || sequence(first: Syntax(call), next: { $0.parent }).contains { parent in
                parent.asProtocol((any DeclGroupSyntax).self)?.inheritanceClause?.inheritedTypes.contains {
                    swiftLintRuleProtocols.contains($0.type.trimmedDescription)
                } == true
            }
        }
    }
}

private let swiftLintModules: Set<String> = [
    "SwiftLint",
    "SwiftLintCore",
    "SwiftLintFramework",
    "SwiftLintBuiltInRules",
]

private let swiftLintRuleProtocols: Set<String> = [
    "Rule",
    "OptInRule",
    "CorrectableRule",
    "SwiftSyntaxRule",
    "SwiftSyntaxCorrectableRule",
    "SourceKitFreeRule",
    "SubstitutionCorrectableRule",
    "AnalyzerRule",
    "ASTRule",
    "CollectingRule",
]

private func exampleArray(_ expression: ExprSyntax) -> ArrayExprSyntax? {
    if let macro = expression.as(MacroExpansionExprSyntax.self), macro.macroName.text == "examples" {
        return macro.arguments.onlyElement?.expression.as(ArrayExprSyntax.self)
    }
    return expression.as(ArrayExprSyntax.self)
}

private let exampleModifiers: Set<String> = [
    "asExample",
    "focused",
    "skipMultiByteOffsetTest",
    "skipDisableCommandTest",
    "skipWrappingInStringTest",
    "skipWrappingInCommentTest",
]

private func exampleCode(_ expression: ExprSyntax) -> StringLiteralExprSyntax? {
    if let literal = expression.as(StringLiteralExprSyntax.self) {
        return literal
    }
    guard let call = expression.as(FunctionCallExprSyntax.self) else { return nil }
    if let member = call.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base,
       exampleModifiers.contains(member.declName.baseName.text) {
        return exampleCode(base)
    }
    guard ["Example", "SwiftLintCore.Example", ".init"].contains(call.calledExpression.trimmedDescription) else {
        return nil
    }
    return call.arguments.first { $0.label?.text == "code" }?.expression.as(StringLiteralExprSyntax.self)
}

private final class ExampleMarkerFinder: SyntaxVisitor {
    var foundMarker = false

    override func visit(_: StringLiteralExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_: RegexLiteralExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_: OperatorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        // Trivia holds comments. Look only at tokens in the embedded example's executable code.
        if token.text.contains("↓"), token.tokenKind != .binaryOperator("↓"), token.tokenKind != .postfixOperator("↓") {
            foundMarker = true
        }
        return .skipChildren
    }
}
