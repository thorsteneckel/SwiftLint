import SwiftSyntax

extension IndentationWidthRule {
    struct ChainContinuation {
        let line: Int
        let receiver: IndentationPrefix
    }

    final class ChainLineVisitor: SyntaxVisitor {
        private let converter: SourceLocationConverter
        private let lines: [String]
        private var seen = Set<AbsolutePosition>()
        private var chains = Set<AbsolutePosition>()
        private var continuations: [(receiver: AbsolutePosition, dot: SourceLocation)] = []

        private init(converter: SourceLocationConverter) {
            self.converter = converter
            lines = converter.sourceLines
            super.init(viewMode: .sourceAccurate)
        }

        static func continuationLines(
            in tree: SourceFileSyntax, converter: SourceLocationConverter
        ) -> [Int: ChainContinuation] {
            let visitor = ChainLineVisitor(converter: converter)
            visitor.walk(tree)
            var results = [Int: ChainContinuation]()
            for continuation in visitor.continuations where visitor.chains.contains(continuation.receiver) {
                let receiver = converter.location(for: continuation.receiver)
                let dot = continuation.dot
                let lineStart = dot.offset - (dot.column - 1)
                let prefix = IndentationPrefix(visitor.lines[receiver.line - 1])
                results[lineStart] = ChainContinuation(line: dot.line, receiver: prefix)
            }
            return results
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            // Nested calls on the same receiver share their first token. Arguments and closures have their own starts.
            let receiver = node.positionAfterSkippingLeadingTrivia
            if !seen.insert(receiver).inserted {
                chains.insert(receiver)
            }
            let callee = node.calledExpression
            let expression = callee.as(GenericSpecializationExprSyntax.self)?.expression ?? callee
            guard let member = expression.as(MemberAccessExprSyntax.self), member.base != nil else { return }
            let dot = converter.location(for: member.period.positionAfterSkippingLeadingTrivia)
            guard dot.line > converter.location(for: receiver).line,
                  lines[dot.line - 1].utf8.prefix(dot.column - 1).allSatisfy({ $0 == 32 || $0 == 9 }) else {
                return
            }
            continuations.append((receiver, dot))
        }
    }
}
