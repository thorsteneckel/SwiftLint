import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct MemberAccessDotPositionRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "member_access_dot_position",
        name: "Member Access Dot Position",
        description: "Place a member-access dot on the same line as the member that follows it.",
        rationale: """
            A leading dot keeps a wrapped property or method recognizable as part of the preceding expression. \
            Keep optional chaining and force-unwrapping punctuation with the preceding expression. This rule \
            checks the dot and member name regardless of how many calls occupy a line.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let name = person.profile.name",
            "let name = person?\n    .name",
            "let name = person!\n    .name",
            "let value = source\n    .make()\n    .value",
            "let value = source . /* member */ value",
            "let range = 1...4",
        ]),
        triggeringExamples: #examples([
            "let name = person ↓.\n    name",
            "let name = person? ↓.\n    name",
            "let value = source.make() ↓.\n    value",
            "let value = source ↓. // Associated member\n    value",
            "let value = source ↓. /* two\nlines */ value",
        ])
    )
}

private extension MemberAccessDotPositionRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: MemberAccessExprSyntax) {
            let member = node.declName.baseName
            guard !node.hasError, node.period.presence == .present, member.presence == .present else { return }
            let dot = node.period.positionAfterSkippingLeadingTrivia
            let name = member.positionAfterSkippingLeadingTrivia
            if locationConverter.location(for: dot).line != locationConverter.location(for: name).line {
                violations.append(dot)
            }
        }
    }
}
