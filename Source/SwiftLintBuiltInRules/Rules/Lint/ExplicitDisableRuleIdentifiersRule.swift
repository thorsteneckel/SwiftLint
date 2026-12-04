import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct ExplicitDisableRuleIdentifiersRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "explicit_disable_rule_identifiers",
        name: "Explicit Disable Rule Identifiers",
        description: "Name the rules being disabled in a SwiftLint command",
        rationale: """
            Report disable-all commands, including line-scoped forms. A matching enable command does not
            make the original suppression specific. A project can exclude generated files in its configuration
            or explicitly disable this rule for a documented exception.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "// swiftlint:disable:next identifier_name",
            "// swiftlint:enable all",
            #"let sample = "// swiftlint:disable all""#,
            "/* swiftlint:disable all */",
        ]),
        triggeringExamples: #examples([
            "// ↓swiftlint:disable all",
            "// ↓swiftlint:disable:this all - generated declaration",
            "// ↓swiftlint:disable:next all",
            "// ↓swiftlint:disable:previous all",
        ])
    )

    func isEnabled(in region: Region, for ruleID: String) -> Bool {
        ruleID != Self.identifier || !region.disabledRuleIdentifiers.contains(RuleIdentifier(Self.identifier))
    }
}

private extension ExplicitDisableRuleIdentifiersRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: TokenSyntax) {
            check(node.leadingTrivia, startingAt: node.position)
            check(node.trailingTrivia, startingAt: node.endPositionBeforeTrailingTrivia)
        }

        private func check(_ trivia: Trivia, startingAt start: AbsolutePosition) {
            var position = start
            for piece in trivia {
                defer { position += piece.sourceLength }
                guard case let .lineComment(comment) = piece,
                      let marker = comment.range(of: "swiftlint:")?.lowerBound else { continue }
                let command = Command(commandString: String(comment[marker...]), line: 0, range: 0..<0)
                guard command.action == .disable, command.modifier != .invalid,
                      command.ruleIdentifiers.contains(.all) else { continue }
                violations.append(position.advanced(by: comment[..<marker].utf8.count))
            }
        }
    }
}
