import Foundation
import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(correctable: true, optIn: true)
struct MultipleStatementsOnOneLineRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "multiple_statements_on_one_line",
        name: "Multiple Statements on One Line",
        description: "Place semicolon-separated statements and declarations on separate lines",
        rationale: """
            This rule checks adjacent items in the same file, block, switch-case body, or member list when a
            semicolon separates them. It compares the end of the preceding item with the start of the next item;
            comments and the semicolon itself do not count as statements. Nested lists and conditional-compilation
            clauses are checked independently. Items containing syntax errors are skipped. This rule does not ban
            trailing semicolons; use trailing_semicolon for those. Automatic correction is limited to a following
            `let` or `var` declaration in a line-aligned sequence with only horizontal whitespace around the
            semicolon. Comments, mixed line endings, inline blocks, and other statements are not corrected.
            Projects can disable the rule or exclude generated files when compact statements are intentional.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "let first = 1\nlet second = 2",
            "let first = 1;\nlet second = 2",
            "let first = 1\n; let second = 2",
            "let first = 1; /* comment\n continues */ let second = 2",
            "let text = \"one; two\"",
            "let text = #\"one; two\"#",
            "let pattern = /one;two/",
            "work(); // comment;\nfinish()",
            "let value = [1, 2, 3]",
            "if condition { work() } else { finish() }",
            "switch value { case 0: work(); case 1: finish(); default: break }",
            "#if DEBUG\nwork()\n#else\nfinish()\n#endif",
            "#sourceLocation(file: \"example.swift\", line: 42)\nwork()\n#sourceLocation()",
            "func test() { work();\n    finish() }",
            "struct Example { let first = 1;\n    let second = 2 }",
            "func test() { work(; finish() }".asExample(excludeFromDocumentation: true),
        ]),
        triggeringExamples: #examples([
            "let first = 1; ↓let second = 2",
            "work(); ↓finish(); ↓cleanup()",
            "work(); /* comment */ ↓finish()",
            "let first = 1; /* comment */ ↓let second = 2",
            "let emoji = \"😀\"; ↓work()",
            "work(); ↓finish()\r\ncleanup()",
            "let first = 1; ↓let second = 2\r\nlet third = 3\n".asExample(testMultiByteOffsets: false),
            "func test() { work(); ↓finish() }",
            "func test() { work(); ↓let value = 2 }",
            "work(); ↓{ finish() }()",
            "let closure = { work(); ↓finish() }",
            "if condition { work(); ↓finish() }",
            "for item in items { work(item); ↓finish() }",
            "guard condition else { cleanup(); ↓return }",
            "switch value { case 0: work(); ↓finish(); default: break }",
            "struct Example { let first = 1; ↓let second = 2 }",
            "protocol Example { func first(); ↓func second() }",
            "enum Example { case first; ↓case second }",
            "work(\n    argument\n); ↓finish()",
            "let result = if condition { 1 } else { 2 }; ↓use(result)",
            "#if DEBUG\nwork(); ↓finish()\n#else\nstart(); ↓stop()\n#endif",
            """
            struct Example {
            #if DEBUG
                let first = 1; ↓let second = 2
            #else
                let third = 3; ↓let fourth = 4
            #endif
            }
            """,
            "func test() { if condition { work(); ↓finish() }; ↓cleanup() }",
            "let broken = ; let first = 1; ↓let second = 2".asExample(excludeFromDocumentation: true),
        ]),
        corrections: #corrections([
            "let first = 1; ↓let second = 2": "let first = 1\nlet second = 2",
            "let first = 1; ↓var second = 2; ↓let third = 3":
                "let first = 1\nvar second = 2\nlet third = 3",
            "func test() {\n\twork(); ↓let value = 2\n}": "func test() {\n\twork()\n\tlet value = 2\n}",
            "let first = 1; ↓let second = 2\r\n".asExample(testMultiByteOffsets: false):
                "let first = 1\r\nlet second = 2\r\n",
            "let emoji = \"😀\"; ↓let second = 2": "let emoji = \"😀\"\nlet second = 2",
            "let first = 1; /* comment */ let second = 2": "let first = 1; /* comment */ let second = 2",
            "func test() { work(); let value = 2 }": "func test() { work(); let value = 2 }",
            "work(); { finish() }()": "work(); { finish() }()",
            "let first = 1; let second = 2\r\nlet third = 3\n".asExample(testMultiByteOffsets: false):
                "let first = 1; let second = 2\r\nlet third = 3\n",
        ])
    )
}

private extension MultipleStatementsOnOneLineRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var sourceBytes = Array(file.contents.utf8)

        private lazy var lineEnding: String? = {
            var found: String?
            var index = 0
            while index < sourceBytes.count {
                let byte = sourceBytes[index]
                if byte == 10 || byte == 13 {
                    let isCRLF = byte == 13 && index + 1 < sourceBytes.count && sourceBytes[index + 1] == 10
                    let ending: String
                    if isCRLF {
                        ending = "\r\n"
                    } else if byte == 13 {
                        ending = "\r"
                    } else {
                        ending = "\n"
                    }
                    if let found, found != ending {
                        return nil
                    }
                    found = ending
                    if isCRLF {
                        index += 1
                    }
                }
                index += 1
            }
            return found ?? "\n"
        }()

        override func visitPost(_ node: CodeBlockItemListSyntax) {
            var chainStart: AbsolutePosition?
            for (previous, current) in zip(node, node.dropFirst()) {
                let previousStart = previous.item.positionAfterSkippingLeadingTrivia
                if chainStart.map({ !sameLine($0, previousStart) }) ?? true {
                    chainStart = previousStart
                }
                guard let semicolon = previous.semicolon, semicolon.presence == .present,
                      !previous.hasError, !current.hasError,
                      previous.item.as(IfConfigDeclSyntax.self) == nil,
                      current.item.as(IfConfigDeclSyntax.self) == nil,
                      previous.item.as(PoundSourceLocationSyntax.self) == nil,
                      current.item.as(PoundSourceLocationSyntax.self) == nil else {
                    chainStart = nil
                    continue
                }
                check(previousEnd: previous.item.endPositionBeforeTrailingTrivia,
                      currentStart: current.item.positionAfterSkippingLeadingTrivia,
                      chainStart: chainStart,
                      simpleVariable: isSimpleVariable(current.item))
            }
        }

        override func visitPost(_ node: MemberBlockItemListSyntax) {
            var chainStart: AbsolutePosition?
            for (previous, current) in zip(node, node.dropFirst()) {
                let previousStart = previous.decl.positionAfterSkippingLeadingTrivia
                if chainStart.map({ !sameLine($0, previousStart) }) ?? true {
                    chainStart = previousStart
                }
                guard let semicolon = previous.semicolon, semicolon.presence == .present,
                      !previous.hasError, !current.hasError,
                      previous.decl.as(IfConfigDeclSyntax.self) == nil,
                      current.decl.as(IfConfigDeclSyntax.self) == nil,
                      previous.decl.as(PoundSourceLocationSyntax.self) == nil,
                      current.decl.as(PoundSourceLocationSyntax.self) == nil else {
                    chainStart = nil
                    continue
                }
                check(previousEnd: previous.decl.endPositionBeforeTrailingTrivia,
                      currentStart: current.decl.positionAfterSkippingLeadingTrivia,
                      chainStart: chainStart,
                      simpleVariable: isSimpleVariable(current.decl))
            }
        }

        private func check(
            previousEnd: AbsolutePosition,
            currentStart: AbsolutePosition,
            chainStart: AbsolutePosition?,
            simpleVariable: Bool
        ) {
            guard sameLine(previousEnd, currentStart) else { return }
            let correction = simpleVariable ? correction(from: previousEnd, to: currentStart, chainStart: chainStart)
                : nil
            violations.append(at: currentStart, correction: correction)
        }

        private func isSimpleVariable(_ node: some SyntaxProtocol) -> Bool {
            guard let declaration = node.as(VariableDeclSyntax.self),
                  let first = declaration.firstToken(viewMode: .sourceAccurate) else { return false }
            return first.tokenKind == .keyword(.let) || first.tokenKind == .keyword(.var)
        }

        private func correction(
            from start: AbsolutePosition,
            to end: AbsolutePosition,
            chainStart: AbsolutePosition?
        ) -> ReasonedRuleViolation.ViolationCorrection? {
            guard let chainStart, sameLine(chainStart, start), let lineEnding else { return nil }
            let anchor = chainStart.utf8Offset
            let begin = start.utf8Offset
            let finish = end.utf8Offset
            guard anchor <= begin, begin < finish, finish <= sourceBytes.count else { return nil }
            var lineStart = anchor
            while lineStart > 0, sourceBytes[lineStart - 1] != 10, sourceBytes[lineStart - 1] != 13 {
                lineStart -= 1
            }
            let indentationBytes = sourceBytes[lineStart..<anchor]
            guard indentationBytes.allSatisfy(isHorizontalWhitespace),
                  let indentation = String(bytes: indentationBytes, encoding: .utf8) else { return nil }
            let separator = sourceBytes[begin..<finish]
            guard separator.filter({ $0 == 59 }).count == 1,
                  separator.allSatisfy({ $0 == 59 || isHorizontalWhitespace($0) }) else { return nil }
            return .init(start: start, end: end, replacement: lineEnding + indentation)
        }

        private func isHorizontalWhitespace(_ byte: UInt8) -> Bool {
            byte == 32 || byte == 9
        }

        private func sameLine(_ first: AbsolutePosition, _ second: AbsolutePosition) -> Bool {
            locationConverter.location(for: first).line == locationConverter.location(for: second).line
        }
    }
}
