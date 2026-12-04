import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MemberAfterOpeningBraceRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "member_after_opening_brace",
        name: "Member After Opening Brace",
        description: "Begin a multiline type or extension body on a new line",
        rationale: """
            This optional style checks whether the first member of a multiline type or extension body begins on
            the same physical line as its opening brace. Classes, structs, enums, actors, protocols, and extensions
            are checked. Empty and single-line bodies are allowed. The first member's first token is used, so an
            attribute on the opening-brace line is included; comments preceding the member are not its tokens.

            A body with syntax errors or missing braces is skipped. A conditional-compilation directive,
            source-location directive, or macro expansion as the first member is also skipped; the rule does not
            evaluate build conditions or expand macros. Nested type bodies are checked independently. Function,
            initializer, accessor, and closure bodies are outside this rule. The related
            `statement_after_opening_brace` rule handles function-like bodies when enabled. Configure this style
            consistently with the project formatter. No automatic correction is provided.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "struct S { let value = 0 }",
            "struct S {\n    let value = 0\n}",
            "struct S {\n}",
            "struct S { /* explanation */\n    let value = 0\n}",
            "struct S { /* explanation\n continued */ let value = 0\n}",
            "struct S { /// Documentation.\n    let value = 0\n}",
            "struct S {\n    @available(*, deprecated)\n    func old() {}\n}",
            "struct S { #if DEBUG\n    let value = 0\n    #endif\n}",
            "struct S { #sourceLocation(file: \"generated.swift\", line: 42)\n    let value = 0\n}",
            "struct S { #example()\n}",
            "func work() { action()\n}",
            "struct S {\n    struct Nested { let value = 0 }\n}",
            "struct S { let value = 0".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "struct S { ↓let value = 0\n}",
            "class C { ↓func work() {}\n}",
            "actor A { ↓var value = 0\n}",
            "enum E { ↓case first\n}",
            "protocol P { ↓func work()\n}",
            "extension S { ↓static var value: Int { 0 }\n}",
            "struct S { ↓@available(*, deprecated)\n    func old() {}\n}",
            "struct S { /* explanation */ ↓let value = 0\n}",
            "struct S { ↓struct Nested { ↓let value = 0\n    }\n}",
            "struct S { ↓let value = 0\r\n}",
            "struct S { ↓let value = 0\r}",
            "let emoji = \"😀\"; struct S { ↓let value = 0\n}",
        ])
    )
}

private extension MemberAfterOpeningBraceRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: MemberBlockSyntax) {
            switch node.parent?.kind {
            case .actorDecl, .classDecl, .enumDecl, .extensionDecl, .protocolDecl, .structDecl:
                break
            default:
                return
            }
            guard !node.hasError, node.leftBrace.presence == .present, node.rightBrace.presence == .present,
                  let first = node.members.first, !first.hasError,
                  !first.decl.is(IfConfigDeclSyntax.self),
                  !first.decl.is(PoundSourceLocationSyntax.self),
                  !first.decl.is(MacroExpansionDeclSyntax.self),
                  let token = first.firstToken(viewMode: .sourceAccurate), token.presence == .present else {
                return
            }
            let opening = locationConverter.location(for: node.leftBrace.positionAfterSkippingLeadingTrivia).line
            let closing = locationConverter.location(for: node.rightBrace.positionAfterSkippingLeadingTrivia).line
            let member = locationConverter.location(for: token.positionAfterSkippingLeadingTrivia).line
            guard opening != closing, opening == member else { return }
            violations.append(token.positionAfterSkippingLeadingTrivia)
        }
    }
}
