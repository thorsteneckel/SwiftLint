import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DirectStringIterationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "direct_string_iteration",
        name: "Direct String Iteration",
        description: "Iterate over a string directly instead of materializing an array of its characters",
        rationale: """
            A Swift `String` iterates by `Character`, including extended grapheme clusters. Building
            `Array(text)` just for the loop materializes the same elements. The analyzer resolves the standard
            sequence initializer and the actual `String` and `[Character]` types. A byte, scalar, or UTF-16 view
            has a different element type and should use the units required by its consumer.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func use(_ text: String) { for character in text { print(character) } }",
            "func use(_ text: String) { for byte in Array(text.utf8) { print(byte) } }",
            "func buffer(_ text: String) -> [Character] { Array(text) }",
        ]),
        triggeringExamples: #examples([
            "func use(_ text: String) { for character in ↓Array(text) { print(character) } }",
            #"func use() { for c in ↓Swift.Array("e\u{301}👩‍👩‍👧‍👦") { print(c) } }"#,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard types[candidate.source] == "Swift.String", types[candidate.call] == "Swift.Array<Swift.Character>"
            else { return nil }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(candidate.name.positionAfterSkippingLeadingTrivia.utf8Offset),
                arguments: compilerArguments
            )
            guard let response = try? request.sendIfNotDisabled() else { return nil }
            let type = SourceKittenDictionary(response)
            guard type.value["key.usr"]?.isEqualTo("s:Sa") == true, type.secondarySymbols.contains(where: {
                $0.value["key.usr"]?.isEqualTo("s:SaySayxGqd__c7ElementQyd__RszSTRd__lufc") == true &&
                    $0.moduleName == "Swift" && $0.value["key.is_system"]?.isEqualTo(true) == true
            }) else { return nil }
            let position = candidate.call.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension DirectStringIterationRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [(call: FunctionCallExprSyntax, source: ExprSyntax, name: TokenSyntax)]()

        override func visitPost(_ node: ForStmtSyntax) {
            guard node.tryKeyword == nil, node.awaitKeyword == nil,
                  let call = node.sequence.as(FunctionCallExprSyntax.self), !call.hasError, call.trailingClosure == nil,
                  let argument = call.arguments.onlyElement, argument.label == nil else { return }
            let callee = call.calledExpression.as(GenericSpecializationExprSyntax.self)?.expression ??
                call.calledExpression
            let name = callee.as(DeclReferenceExprSyntax.self)?.baseName ??
                callee.as(MemberAccessExprSyntax.self)?.declName.baseName
            guard let name, name.text == "Array" else { return }
            candidates.append((call, argument.expression, name))
        }
    }
}
