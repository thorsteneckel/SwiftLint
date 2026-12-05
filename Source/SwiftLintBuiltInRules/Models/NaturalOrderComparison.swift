import Foundation
import SwiftLintCore
import SwiftSyntax

/// Sequence operations that spell out the standard ascending comparison on the elements themselves.
enum NaturalOrderComparison {
    static func positions(
        in file: SwiftLintFile,
        compilerArguments: [String],
        members: Set<String>
    ) -> [AbsolutePosition] {
        guard let path = file.path, compilerArguments.contains(path.filepath), let tree = file.foldedSyntaxTree
        else { return [] }
        let visitor = Visitor(members: members)
        visitor.walk(tree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let contents = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            let name = candidate.member.text
            guard candidate.member.refersToStandardLibrarySymbol(
                named: "\(name)(by:)", in: path, compilerArguments: compilerArguments
            ), candidate.comparison.refersToStandardLibrarySymbol(
                named: "<(_:_:)", in: path, compilerArguments: compilerArguments
            ), let preview = candidate.sourceWithoutPredicate(contents) else { return nil }
            let standard = SourceKitEditorPreview.verify(
                preview, replacing: path, compilerArguments: compilerArguments
            ) {
                candidate.member.refersToStandardLibrarySymbol(named: "\(name)()", in: $0, compilerArguments: $1)
            }
            guard standard else { return nil }
            return candidate.member.positionAfterSkippingLeadingTrivia
        }
    }
}

private extension NaturalOrderComparison {
    struct Candidate {
        let member: TokenSyntax
        let comparison: TokenSyntax
        let end: AbsolutePosition

        func sourceWithoutPredicate(_ bytes: [UInt8]) -> String? {
            let start = member.endPositionBeforeTrailingTrivia.utf8Offset
            guard start <= end.utf8Offset, end.utf8Offset <= bytes.count else { return nil }
            var preview = bytes
            preview.replaceSubrange(start..<end.utf8Offset, with: "()".utf8)
            return String(bytes: preview, encoding: .utf8)
        }
    }

    final class Visitor: SyntaxVisitor {
        private let members: Set<String>
        var candidates = [Candidate]()

        init(members: Set<String>) {
            self.members = members
            super.init(viewMode: .sourceAccurate)
        }

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.additionalTrailingClosures.isEmpty,
                  let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.base?.is(DeclReferenceExprSyntax.self) == true,
                  members.contains(member.declName.baseName.text), let comparison = node.naturalOrderPredicate
            else { return }
            candidates.append(Candidate(member: member.declName.baseName, comparison: comparison,
                                        end: node.endPositionBeforeTrailingTrivia))
        }
    }
}

private extension FunctionCallExprSyntax {
    var naturalOrderPredicate: TokenSyntax? {
        if arguments.isEmpty {
            return trailingClosure?.naturalOrderToken
        }
        guard trailingClosure == nil, let argument = arguments.onlyElement, argument.label?.text == "by"
        else { return nil }
        if let reference = argument.expression.as(DeclReferenceExprSyntax.self), reference.baseName.text == "<" {
            return reference.baseName
        }
        return argument.expression.as(ClosureExprSyntax.self)?.naturalOrderToken
    }
}

private extension ClosureExprSyntax {
    var naturalOrderToken: TokenSyntax? {
        guard signature?.capture == nil, signature?.attributes.isEmpty != false,
              signature?.effectSpecifiers == nil, let item = statements.onlyElement else { return nil }
        let expression = item.item.as(ReturnStmtSyntax.self)?.expression ?? item.item.as(ExprSyntax.self)
        guard let infix = expression?.as(InfixOperatorExprSyntax.self),
              let token = infix.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              token.text == "<", let left = infix.leftOperand.as(DeclReferenceExprSyntax.self)?.baseName,
              let right = infix.rightOperand.as(DeclReferenceExprSyntax.self)?.baseName else { return nil }
        let names: [String]
        switch signature?.parameterClause {
        case nil: names = ["$0", "$1"]
        case let .simpleInput(list): names = list.map(\.name.text)
        case let .parameterClause(clause):
            guard clause.parameters.allSatisfy({ $0.attributes.isEmpty && $0.modifiers.isEmpty }) else { return nil }
            names = clause.parameters.map { ($0.secondName ?? $0.firstName).text }
        @unknown default: return nil
        }
        guard names.count == 2, names[0].utf8.elementsEqual(left.text.utf8),
              names[1].utf8.elementsEqual(right.text.utf8)
        else { return nil }
        return token
    }
}
