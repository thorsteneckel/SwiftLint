import SwiftLintCore
import SwiftSyntax

@SwiftSyntaxRule(optIn: true)
struct DocCEmptyFunctionSignatureSummaryRule: Rule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "docc_empty_function_signature_summary",
        name: "DocC Empty Function Signature Summary",
        description: "Review a documentation line repeating a simple function signature",
        rationale: """
            This optional advisory reports one directly attached `/// func name()` documentation line that
            exactly repeats the written signature of a nonlocal, parameterless function with a simple ASCII name.
            It checks only the exact `func name()` spelling with one space and no modifiers, attributes, generic
            parameters, effects, return clause, or where clause. The finding is on the documentation line, so
            `disable:next` before that line suppresses it; `disable:this` on the following function line does not.

            Adjacent multiline or block documentation, separated comments, Markdown, other signature spellings,
            enclosing attributed, conditional-compilation or macro contexts, local functions, and malformed nodes
            are outside this check. Conditional compilation or macros inside the function body are not inspected.
            The rule does not parse general DocC, assess externally provided or inherited documentation, establish
            that repetition is unintended, or claim complete parity with another language's rule. No automatic
            removal or rewriting is offered. `missing_docs` and `orphaned_doc_comment` address documentation
            presence and attachment rather than this exact repeated spelling.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            "/// Performs work.\nfunc work() {}",
            "/// func other()\nfunc work() {}",
            "/// func work() runs a task.\nfunc work() {}",
            "/// `func work()`\nfunc work() {}",
            "/// func work()\n/// More details.\nfunc work() {}",
            "/// func work()\n\nfunc work() {}",
            "/// func work()\nprivate func work() {}",
            "/// func work()\nfunc work(x: Int) {}",
            "/// func work()\nfunc work() -> Int { 1 }",
            "/// func work()\n@MainActor func work() {}",
        ]),
        triggeringExamples: #examples([
            "↓/// func work()\nfunc work() {}",
            "struct Box {\n↓/// func start()\nfunc start() {}\n}",
        ])
    )
}

private extension DocCEmptyFunctionSignatureSummaryRule {
    final class Visitor: ViolationsSyntaxVisitor<ConfigurationType> {
        private lazy var bytes = Array(file.contents.utf8)

        override func visitPost(_ node: FunctionDeclSyntax) {
            let clause = node.signature.parameterClause
            guard !node.hasError, node.attributes.isEmpty, node.modifiers.isEmpty,
                  node.funcKeyword.presence == .present, node.name.presence == .present,
                  case .identifier = node.name.tokenKind, isSimpleIdentifier(node.name.text),
                  node.genericParameterClause == nil, node.genericWhereClause == nil,
                  node.signature.effectSpecifiers == nil, node.signature.returnClause == nil,
                  clause.leftParen.presence == .present, clause.rightParen.presence == .present,
                  clause.parameters.isEmpty, !hasExcludedAncestor(node),
                  hasExactWrittenSignature(node), let first = node.firstToken(viewMode: .sourceAccurate),
                  let position = matchingComment(in: first.leadingTrivia, startingAt: first.position,
                                                 name: node.name.text) else { return }
            violations.append(position)
        }

        private func hasExactWrittenSignature(_ node: FunctionDeclSyntax) -> Bool {
            let start = node.funcKeyword.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = node.signature.parameterClause.rightParen.endPositionBeforeTrailingTrivia.utf8Offset
            guard start >= 0, start <= end, end <= bytes.count else { return false }
            return bytes[start..<end].elementsEqual("func \(node.name.text)()".utf8)
        }

        private func isSimpleIdentifier(_ name: String) -> Bool {
            guard name != "_", let first = name.utf8.first,
                  (65...90).contains(first) || (97...122).contains(first) || first == 95 else { return false }
            return name.utf8.dropFirst().allSatisfy {
                (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95
            }
        }

        private func matchingComment(
            in trivia: Trivia,
            startingAt start: AbsolutePosition,
            name: String
        ) -> AbsolutePosition? {
            var offset = start
            var candidate: AbsolutePosition?
            var docCount = 0
            var hasDocBlock = false
            var inGroup = false
            var lineBreaks = 0
            for piece in trivia {
                defer { offset += piece.sourceLength }
                switch piece {
                case .docLineComment(let comment) where !comment.hasPrefix("////"):
                    if !inGroup || lineBreaks > 1 {
                        candidate = nil
                        docCount = 0
                        hasDocBlock = false
                    }
                    inGroup = true
                    docCount += 1
                    if docCount == 1, comment == "/// func \(name)()" {
                        candidate = offset
                    }
                    lineBreaks = 0
                case .docBlockComment:
                    if !inGroup || lineBreaks > 1 {
                        candidate = nil
                        docCount = 0
                    }
                    inGroup = true
                    hasDocBlock = true
                    lineBreaks = 0
                case .newlines(let count), .carriageReturns(let count), .carriageReturnLineFeeds(let count):
                    if inGroup {
                        lineBreaks += count
                    }
                case .spaces, .tabs:
                    break
                default:
                    candidate = nil
                    docCount = 0
                    hasDocBlock = false
                    inGroup = false
                    lineBreaks = 0
                }
            }
            return inGroup && !hasDocBlock && docCount == 1 && lineBreaks == 1 ? candidate : nil
        }

        private func hasExcludedAncestor(_ node: some SyntaxProtocol) -> Bool {
            var ancestor = node.parent
            while let current = ancestor {
                if current.is(IfConfigDeclSyntax.self) || current.is(MacroExpansionExprSyntax.self) ||
                    current.is(MacroExpansionDeclSyntax.self) || current.is(AttributeSyntax.self) ||
                    current.is(FunctionDeclSyntax.self) || current.is(InitializerDeclSyntax.self) ||
                    current.is(DeinitializerDeclSyntax.self) || current.is(AccessorBlockSyntax.self) ||
                    current.is(ClosureExprSyntax.self) {
                    return true
                }
                if let declaration = current.asProtocol((any WithAttributesSyntax).self),
                   !declaration.attributes.isEmpty {
                    return true
                }
                ancestor = current.parent
            }
            return false
        }
    }
}
