import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantFullArraySliceRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_full_array_slice",
        name: "Redundant Full Array Slice",
        description: "Use the original array when constructing the same array from its full slice",
        rationale: """
            Applying the unbounded standard subscript to an Array and immediately materializing the slice as an
            Array of the same type preserves all its elements. This analyzer checks the initializer, subscript,
            and canonical types before suggesting the original named value. It preserves partial slices, slices
            with their own index base, and user-defined overloads.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func copy(_ a: [Int]) -> [Int] { Array(a.dropFirst()) }",
            "func copy(_ a: ArraySlice<Int>) -> [Int] { Array(a[...]) }",
            "func slice(_ a: [Int]) -> ArraySlice<Int> { a[...] }",
        ]),
        triggeringExamples: #examples([
            "func copy(_ a: [Int]) -> [Int] { ↓Array(a[...]) }",
            "func copy<T>(_ a: [T]) -> [T] { ↓[T](a[...]) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = FullArraySlices(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let initializers = StandardArrayInitializers.positions(
            in: file, path: path, compilerArguments: compilerArguments
        )
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard initializers.contains(candidate.position), let type = types[candidate.slice.calledExpression],
                  type.hasPrefix("Swift.Array<"), type == types[candidate.call],
                  isFullArraySubscript(candidate.slice, path: path, arguments: compilerArguments) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: candidate.position)
            )
        }
    }

    private func isFullArraySubscript(_ slice: SubscriptCallExprSyntax, path: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath,
            offset: ByteCount(slice.leftSquare.positionAfterSkippingLeadingTrivia),
            arguments: arguments
        )
        guard let response = try? request.sendIfNotDisabled() else { return false }
        return response["key.is_system"]?.isEqualTo(true) == true && response["key.modulename"] as? String == "Swift" &&
            response["key.usr"] as? String == "s:SMsEy11SubSequenceQzys15UnboundedRange_OXEcip"
    }
}

private struct SliceCandidate {
    let call: FunctionCallExprSyntax
    let slice: SubscriptCallExprSyntax
    let position: AbsolutePosition
}

private final class FullArraySlices: SyntaxVisitor {
    var candidates = [SliceCandidate]()

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let argument = node.arguments.onlyElement, argument.label == nil,
              let slice = argument.expression.as(SubscriptCallExprSyntax.self),
              slice.calledExpression.is(DeclReferenceExprSyntax.self),
              let range = slice.arguments.onlyElement, range.label == nil, range.expression.trimmedDescription == "...",
              let position = initializerPosition(node.calledExpression) else { return .visitChildren }
        candidates.append(SliceCandidate(call: node, slice: slice, position: position))
        return .visitChildren
    }

    private func initializerPosition(_ expression: ExprSyntax) -> AbsolutePosition? {
        if let specialization = expression.as(GenericSpecializationExprSyntax.self) {
            return initializerPosition(specialization.expression)
        }
        if let member = expression.as(MemberAccessExprSyntax.self) {
            return member.declName.positionAfterSkippingLeadingTrivia
        }
        guard expression.is(DeclReferenceExprSyntax.self) || expression.is(ArrayExprSyntax.self) else { return nil }
        return expression.positionAfterSkippingLeadingTrivia
    }
}
