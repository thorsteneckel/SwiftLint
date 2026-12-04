import Foundation
import SwiftLintCore
import SwiftSyntax

struct RedundantRemovalCheckRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_removal_check",
        name: "Redundant Removal Check",
        description: "Remove the member directly when a membership check only guards its removal",
        rationale: """
            A Swift set or dictionary leaves a missing member alone. Its remove method returns the removed
            element or value, which can be inspected when needed. A dictionary's outer optional distinguishes
            a missing key from a stored nil. The analyzer checks the selected operations, plain mutable
            bindings and stable scalar keys so skipping the extra lookup preserves program behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func clear(_ ids: inout Set<Int>, id: Int) { if ids.contains(id) { print(id); ids.remove(id) } }",
            "func clear(_ ids: inout Set<Int>, id: Int) { ids.remove(id) }",
        ]),
        triggeringExamples: #examples([
            "func clear(_ ids: inout Set<Int>, id: Int) { ↓if ids.contains(id) { ids.remove(id) } }",
            "func clear(_ map: inout [Int: Int?]) { ↓if map[1] != nil { map.removeValue(forKey: 1) } }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard let tree = file.foldedSyntaxTree else { return [] }
        let finder = RemovalVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(types, file: file, path: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: candidate.position)
            let reason = "Remove the member directly with `\(candidate.directRemoval)`"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private struct GuardedRemoval {
    let membership: CollectionMemberLookup
    let removal: CollectionMemberLookup
    let comparison: TokenSyntax?
    let position: AbsolutePosition
    let directRemoval: String

    func matches(_ types: SourceKitExpressionTypes, file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
        membership.matches(removal, comparison: comparison, types: types, file: file, arguments: arguments) &&
            MutableLocalBinding(membership.base, file: file, path: path, arguments: arguments) != nil
    }
}

private final class RemovalVisitor: SyntaxVisitor {
    var candidates = [GuardedRemoval]()

    override func visitPost(_ node: IfExprSyntax) {
        guard !node.hasError, node.elseBody == nil,
              node.parent?.as(ExpressionStmtSyntax.self)?.parent?.is(CodeBlockItemSyntax.self) == true,
              let condition = node.conditions.onlyElement?.condition,
              let (membership, comparison) = CollectionMemberLookup.check(condition),
              let statement = node.body.statements.onlyElement?.item.as(ExprSyntax.self),
              let (removal, direct) = remove(statement) else { return }
        let position = node.ifKeyword.positionAfterSkippingLeadingTrivia
        candidates.append(GuardedRemoval(membership: membership, removal: removal, comparison: comparison,
                                         position: position, directRemoval: direct))
    }

    private func remove(_ expression: ExprSyntax) -> (CollectionMemberLookup, String)? {
        let call: FunctionCallExprSyntax?
        if let assignment = expression.as(InfixOperatorExprSyntax.self),
           assignment.operator.is(AssignmentExprSyntax.self) {
            if assignment.rightOperand.is(NilLiteralExprSyntax.self),
               let access = assignment.leftOperand.as(SubscriptCallExprSyntax.self),
               let member = CollectionMemberLookup(access) {
                return (member, expression.trimmedDescription)
            }
            guard assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) else { return nil }
            call = assignment.rightOperand.as(FunctionCallExprSyntax.self)
        } else {
            call = expression.as(FunctionCallExprSyntax.self)
        }
        guard let call,
              let member = CollectionMemberLookup(call, named: "remove", label: nil, dictionary: false) ??
                  CollectionMemberLookup(call, named: "removeValue", label: "forKey", dictionary: true)
        else { return nil }
        return (member, "_ = " + call.trimmedDescription)
    }
}
