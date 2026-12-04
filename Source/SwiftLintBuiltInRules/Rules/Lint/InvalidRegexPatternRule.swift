import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct InvalidRegexPatternRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "invalid_regex_pattern",
        name: "Invalid Regex Pattern",
        description: "Use a valid constant pattern when constructing a regular expression",
        rationale: """
            A missing bracket or unsupported escape in a runtime regex initializer may be discovered only
            when the code executes. This rule asks Swift Regex or Foundation NSRegularExpression on the lint
            host to compile the decoded constant pattern. It recognizes direct calls to these initializer names
            and known Foundation option literals, including arrays. Engine behavior can vary between platforms
            or runtime versions. Interpolated strings and dynamic options are skipped. The compiler already checks
            native regex literals. Intentional invalid-pattern fixtures can disable the rule locally.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            #"let regex = try Regex("[a-z]+")"#,
            #"let regex = try NSRegularExpression(pattern: "[", options: .ignoreMetacharacters)"#,
            #"let regex = try Regex("\(pattern)")"#,
            #"let regex = try NSRegularExpression(pattern: "[", options: options)"#,
            #"let pattern = "[""#,
        ]),
        triggeringExamples: #examples([
            #"let regex = try Regex(↓"[")"#,
            #"let regex = try Regex<AnyRegexOutput>(↓"(")"#,
            #"let regex = try NSRegularExpression(pattern: ↓"[a-z", options: [.caseInsensitive, .anchorsMatchLines])"#,
        ])
    )
}

private extension InvalidRegexPatternRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let pattern = StaticRegexPattern(node, allowedOptions: StaticRegexPattern.allICUOptions),
                  !pattern.isValid else { return }
            violations.append(pattern.position)
        }
    }
}
