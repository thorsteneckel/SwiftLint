import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct OuterLoopContinueRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "outer_loop_continue",
        name: "Outer Loop Continue",
        description: "Avoid continuing an outer loop across another loop",
        rationale: """
            This optional rule reports a labelled `continue` that targets a surrounding `for`, `while`, or
            `repeat` loop while another loop lies between the statement and that target. Unlabelled continues
            and labels referring to the innermost loop are allowed, including an unlabelled guard filter.
            Switches and other non-loop constructs do not increase the loop depth.

            Labels are resolved syntactically against enclosing statements, including backticked spellings.
            Identifier spelling is compared as UTF-8 bytes without Unicode normalization. The rule stops at
            callable, type-member, and defer boundaries and skips malformed or unresolved paths.
            Every syntactically visible conditional-compilation branch is checked without evaluating build
            settings. Macros are not expanded. This rule does not rewrite control flow or offer corrections.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "for item in items { if skip(item) { continue } }",
            "for item in items { guard valid(item) else { continue }; work(item) }",
            "outer: for item in items { continue outer }",
            "outer: for item in items { switch item { case 0: continue outer; default: break } }",
            "outer: for a in xs { inner: while ready { continue inner } }",
            "café: for a in xs { while ready { continue cafe\u{301} } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { outer: while ready { continue outer } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { outer: switch a { default: for b in ys { continue outer } } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { while ready { let f = { continue outer } } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { while ready { func f() { continue outer } } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { while ready { defer { continue outer } } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { while ready { continue missing } }"
                .asExample(excludeFromDocumentation: true),
            "outer: for a in xs { while ready { continue outer"
                .asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "outer: for a in xs { for b in ys { continue ↓outer } }",
            "café: for a in xs { for b in ys { continue ↓café } }",
            "cafe\u{301}: for a in xs { café: while ready { continue ↓cafe\u{301} } }",
            "outer: for a in xs { while ready { continue ↓outer } }",
            "outer: while ready { repeat { continue ↓outer } while again }",
            "outer: repeat { for item in items { continue ↓outer } } while again",
            "outer: for a in xs { while ready { repeat { continue ↓outer } while again } }",
            "outer: for a in xs { for b in ys { switch b { default: continue ↓outer } } }",
            "outer: for a in xs { for b in ys { continue ↓`outer` } }",
            "`repeat`: for a in xs { while ready { continue ↓`repeat` } }",
            "outer: for a in xs { while ready {\n#if DEBUG\ncontinue ↓outer\n#endif\n} }",
        ])
    )
}

private extension OuterLoopContinueRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        override func visitPost(_ node: ContinueStmtSyntax) {
            guard !node.hasError, let label = node.label, let targetName = labelName(label) else { return }
            var parent = Syntax(node).parent
            var loopCount = 0

            while let current = parent {
                if isScopeBoundary(current) {
                    return
                }
                if isLoop(current) {
                    guard !current.hasError else { return }
                    loopCount += 1
                }
                if let labeled = current.as(LabeledStmtSyntax.self), let currentName = labelName(labeled.label),
                   currentName.utf8.elementsEqual(targetName.utf8) {
                    guard !labeled.hasError, isLoop(Syntax(labeled.statement)), loopCount > 1 else { return }
                    violations.append(label.positionAfterSkippingLeadingTrivia)
                    return
                }
                parent = current.parent
            }
        }

        private func isLoop(_ node: Syntax) -> Bool {
            node.is(ForStmtSyntax.self) || node.is(WhileStmtSyntax.self) || node.is(RepeatStmtSyntax.self)
        }

        private func isScopeBoundary(_ node: Syntax) -> Bool {
            node.is(FunctionDeclSyntax.self) || node.is(InitializerDeclSyntax.self) ||
                node.is(DeinitializerDeclSyntax.self) || node.is(ClosureExprSyntax.self) ||
                node.is(AccessorBlockSyntax.self) || node.is(MemberBlockSyntax.self) || node.is(DeferStmtSyntax.self)
        }

        private func labelName(_ token: TokenSyntax) -> String? {
            guard token.presence == .present, case .identifier = token.tokenKind else { return nil }
            let name = token.text
            if name.first == "`", name.last == "`", name.count >= 2 {
                return String(name.dropFirst().dropLast())
            }
            return name
        }
    }
}
