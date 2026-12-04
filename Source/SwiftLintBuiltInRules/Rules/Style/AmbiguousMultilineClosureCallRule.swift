import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct AmbiguousMultilineClosureCallRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "ambiguous_multiline_closure_call",
        name: "Ambiguous Multiline Closure Call",
        description: "Make the attachment of this trailing closure explicit",
        rationale: """
            A brace aligned with a new statement can look like the start of an independently invoked closure.
            Swift can attach it to the preceding call, then call that function's result. The analyzer checks
            that an explicit statement boundary gives two different, well-typed statements. It also checks
            that placing the opening brace at the end of the preceding call preserves the parsed expression.

            Keep the brace with the preceding call if the current behavior is intended. Separate the statements
            explicitly if the closure should run independently.
            """,
        kind: .style,
        nonTriggeringExamples: #examples([
            """
            func build(_ action: () -> Void) -> () -> Void { action(); return {} }
            func use() {
                build()
                { print("step") }()
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            func build() {}
            func build(_ action: () -> Void) -> () -> Void { action(); return {} }
            func use() {
                build()
                ↓{ print("step") }()
            }
            """,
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
        guard visitor.calls.isNotEmpty, path.passesSourceKitTypeChecking(compilerArguments: compilerArguments)
        else { return [] }
        let bytes = Array(file.contents.utf8)
        return visitor.calls.compactMap { candidate in
            guard let separated = candidate.checkLayouts(bytes),
                  path.withTypeCheckedBuffer(contents: separated, compilerArguments: compilerArguments,
                                             check: { _, _ in true }) else { return nil }
            let location = Location(file: file, position: candidate.brace)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension AmbiguousMultilineClosureCallRule {
    struct Candidate {
        let statement: CodeBlockItemSyntax
        let close: AbsolutePosition
        let brace: AbsolutePosition

        func checkLayouts(_ bytes: [UInt8]) -> String? {
            let start = statement.positionAfterSkippingLeadingTrivia
            let gap = close.utf8Offset..<brace.utf8Offset
            guard gap.contains(where: { bytes[$0] == 10 || bytes[$0] == 13 }),
                  bytes[gap].allSatisfy({ [9, 10, 13, 32].contains($0) }),
                  let originalIndent = Self.indentation(at: start, in: bytes),
                  let braceIndent = Self.indentation(at: brace, in: bytes),
                  originalIndent.starts(with: braceIndent) else { return nil }

            var joined = bytes
            joined[brace.utf8Offset] = 32
            joined.insert(contentsOf: " {".utf8, at: close.utf8Offset)
            guard let joinedSource = String(bytes: joined, encoding: .utf8),
                  let attached = Self.item(at: start, in: joinedSource),
                  Self.sameTree(Syntax(statement), Syntax(attached)) else { return nil }

            var split = bytes
            split.insert(59, at: close.utf8Offset)
            guard let separated = String(bytes: split, encoding: .utf8),
                  let first = Self.item(at: start, in: separated), let semicolon = first.semicolon,
                  let head = first.item.as(FunctionCallExprSyntax.self), head.trailingClosure == nil,
                  let next = semicolon.nextToken(viewMode: .sourceAccurate),
                  let closure = next.parent?.as(ClosureExprSyntax.self), closure.leftBrace.id == next.id,
                  let call = closure.parent?.as(FunctionCallExprSyntax.self),
                  call.calledExpression.id == closure.id, let second = call.parent?.as(CodeBlockItemSyntax.self),
                  first.parent?.id == second.parent?.id else { return nil }
            return separated
        }

        private static func indentation(at position: AbsolutePosition, in bytes: [UInt8]) -> ArraySlice<UInt8>? {
            let prefix = bytes[..<position.utf8Offset]
            let start = prefix.lastIndex { $0 == 10 || $0 == 13 }.map { $0 + 1 } ?? 0
            let indentation = prefix[start...]
            return indentation.allSatisfy { $0 == 9 || $0 == 32 } ? indentation : nil
        }

        private static func item(at start: AbsolutePosition, in source: String) -> CodeBlockItemSyntax? {
            let tree = Parser.parse(source: source)
            guard !tree.hasError, let token = tree.token(at: start) else { return nil }
            return sequence(first: Syntax(token), next: \.parent).compactMap { $0.as(CodeBlockItemSyntax.self) }.first
        }

        private static func sameTree(_ lhs: Syntax, _ rhs: Syntax) -> Bool {
            guard lhs.kind == rhs.kind else { return false }
            if let token = lhs.as(TokenSyntax.self), let other = rhs.as(TokenSyntax.self) {
                return token.tokenKind == other.tokenKind && token.presence == other.presence
            }
            return lhs.children(viewMode: .all).elementsEqual(rhs.children(viewMode: .all), by: sameTree)
        }
    }

    final class Visitor: SyntaxVisitor {
        var calls = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard let statement = node.parent?.as(CodeBlockItemSyntax.self),
                  node.arguments.isEmpty, node.leftParen != nil, node.trailingClosure == nil,
                  let first = node.calledExpression.as(FunctionCallExprSyntax.self), let close = first.rightParen,
                  let block = first.trailingClosure, first.additionalTrailingClosures.isEmpty else { return }
            calls.append(Candidate(statement: statement, close: close.endPositionBeforeTrailingTrivia,
                                   brace: block.leftBrace.positionAfterSkippingLeadingTrivia))
        }
    }
}
