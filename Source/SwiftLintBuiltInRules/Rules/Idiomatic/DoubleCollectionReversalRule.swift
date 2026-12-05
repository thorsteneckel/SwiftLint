import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DoubleCollectionReversalRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "double_collection_reversal",
        name: "Double Collection Reversal",
        description: "Use the original collection when reversing a standard reversal view returns its base",
        rationale: """
            A standard bidirectional reversal view returns its original collection when reversed again.
            For arrays and array slices this also restores the same indices, including a nonzero slice
            start. The analyzer verifies the two methods, the intermediate view and the receiver's type
            and declarations in context. A materialized array or a custom reversal can behave differently.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ a: [Int]) -> [Int] { Array(a.reversed()) }",
            "func f(_ s: ArraySlice<Int>) -> [Int] { Array(s.reversed()).reversed() }",
        ]),
        triggeringExamples: #examples([
            "func f(_ a: [Int]) -> [Int] { a.↓reversed().reversed() }",
            "func f(_ s: ArraySlice<Int>) -> ArraySlice<Int> { s.↓reversed().reversed() }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard compilerArguments.isNotEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard visitor.candidates.isNotEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard let type = types[candidate.base], ["Swift.Array<", "Swift.ArraySlice<", "Swift.ContiguousArray<"]
                .contains(where: { type.hasPrefix($0) }),
                types[candidate.call] == type, types[candidate.inner] == "Swift.ReversedCollection<\(type)>",
                candidate.standardReversals(in: path, args: compilerArguments),
                candidate.preservesReceiver(type: type, contents: bytes, path: path, args: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.first.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private extension DoubleCollectionReversalRule {
    struct Candidate {
        let call: FunctionCallExprSyntax
        let inner: FunctionCallExprSyntax
        let base: ExprSyntax
        let first: TokenSyntax
        let second: TokenSyntax
        let names: [TokenSyntax]

        init?(_ call: FunctionCallExprSyntax) {
            guard !call.hasError, let outer = Self.reversal(call),
                  let inner = outer.base?.as(FunctionCallExprSyntax.self), let member = Self.reversal(inner),
                  let base = member.base, let names = Self.receiverNames(base),
                  call.tokens(viewMode: .sourceAccurate).allSatisfy({
                      !$0.leadingTrivia.containsComments && !$0.trailingTrivia.containsComments
                  }) else { return nil }
            self.call = call
            self.inner = inner
            self.base = base
            first = member.declName.baseName
            second = outer.declName.baseName
            self.names = names
        }

        private static func reversal(_ call: FunctionCallExprSyntax) -> MemberAccessExprSyntax? {
            guard call.arguments.isEmpty, call.trailingClosure == nil,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "reversed" else { return nil }
            return member
        }

        private static func receiverNames(_ base: ExprSyntax) -> [TokenSyntax]? {
            let reference: ExprSyntax
            if let call = base.as(FunctionCallExprSyntax.self) {
                guard call.arguments.isEmpty, call.trailingClosure == nil else { return nil }
                reference = call.calledExpression
            } else {
                reference = base
            }
            if let name = reference.as(DeclReferenceExprSyntax.self) {
                return [name.baseName]
            }
            guard let member = reference.as(MemberAccessExprSyntax.self),
                  let owner = member.base?.as(DeclReferenceExprSyntax.self) else { return nil }
            return [owner.baseName, member.declName.baseName]
        }

        private func symbol(_ token: TokenSyntax, in path: URL, args: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: args
            )
            return (try? request.sendIfNotDisabled()).flatMap { $0["key.usr"] as? String }
        }

        func standardReversals(in path: URL, args: [String]) -> Bool {
            let view = "s:SKsE8reverseds18ReversedCollectionVyxGyF"
            guard let selected = symbol(first, in: path, args: args),
                  selected == view || selected.hasPrefix(view + "::SYNTHESIZED::") else { return false }
            return symbol(second, in: path, args: args) == "s:s18ReversedCollectionV8reversedxyF"
        }

        func preservesReceiver(type: String, contents: [UInt8], path: URL, args: [String]) -> Bool {
            let initial = names.compactMap { symbol($0, in: path, args: args) }
            let start = base.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = base.endPositionBeforeTrailingTrivia.utf8Offset
            let finish = call.endPositionBeforeTrailingTrivia.utf8Offset
            guard initial.count == names.count, start < end, finish <= contents.count else { return false }
            var bytes = contents
            bytes.removeSubrange(end..<finish)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, args in
                let types = SourceKitExpressionTypes(file: file, compilerArguments: args)
                return types[start..<end] == type &&
                    names.compactMap { symbol($0, in: file, args: args) } == initial
            }
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let candidate = Candidate(node) {
                candidates.append(candidate)
            }
        }
    }
}
