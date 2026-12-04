import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DiscardedVoidMapRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "discarded_void_map",
        name: "Discarded Void Map",
        description: "Use a loop for side effects when discarding the Void results of Array.map",
        rationale: """
            Array.map eagerly creates one result per input. A loop expresses the intent when the transform returns
            Void and the caller discards the array. This analyzer checks the type-checked call and the standard
            library symbol. It recognizes explicit discards, and bare calls when the compiler confirms that their
            result is unused. It leaves consumed arrays, lazy transformations, and project overloads alone.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func use() { _ = [1, 2].map { $0 + 1 } }",
            "func use() -> [Void] { [1, 2].map { print($0) } }",
            "func use() { _ = [1, 2].lazy.map { print($0) } }",
        ]),
        triggeringExamples: #examples([
            "func use() { _ = [1, 2].↓map { print($0) } }",
            "func use() { [1, 2].↓map { print($0) } }",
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
        let finder = MapCalls(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }

        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let candidates = finder.candidates.filter { types[$0.call] == "Swift.Array<()>" }
        lazy var unused = unusedCallPositions(file: file, path: path, arguments: compilerArguments)
        return candidates.compactMap { candidate in
            guard candidate.use == .discarded || unused.contains(candidate.position),
                  isStandardArrayMap(at: candidate.position, path: path, arguments: compilerArguments) else {
                return nil
            }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: candidate.position)
            )
        }
    }

    private func isStandardArrayMap(at position: AbsolutePosition, path: URL, arguments: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(position), arguments: arguments
        )
        guard let response = try? request.sendIfNotDisabled(),
              response["key.is_system"]?.isEqualTo(true) == true,
              response["key.modulename"] as? String == "Swift", response["key.name"] as? String == "map(_:)",
              let usr = response["key.usr"] as? String else { return false }
        // SourceKit identifies a protocol-extension member as synthesized for its concrete receiver.
        return usr.hasSuffix("::SYNTHESIZED::s:Sa") || usr.hasPrefix("s:Sa3map")
    }

    private func unusedCallPositions(file: SwiftLintFile, path: URL, arguments: [String]) -> Set<AbsolutePosition> {
        let request = Request.customRequest(request: [
            "key.request": UID("source.request.diagnostics"),
            "key.sourcefile": path.filepath,
            "key.compilerargs": arguments,
        ])
        guard let response = try? request.sendIfNotDisabled(),
              let diagnostics = response["key.diagnostics"] as? [[String: any SourceKitRepresentable]]
        else { return [] }
        return Set(diagnostics.compactMap { diagnostic in
            guard diagnostic["key.id"] as? String == "expression_unused_result_call",
                  path.matchesSourceKitFilePath(diagnostic["key.filepath"] as? String),
                  let line = diagnostic["key.line"] as? Int64,
                  let column = diagnostic["key.column"] as? Int64 else { return nil }
            return file.locationConverter.position(ofLine: Int(line), column: Int(column))
        })
    }
}

private enum MapUse { case discarded, statement }

private struct MapCandidate {
    let call: FunctionCallExprSyntax
    let position: AbsolutePosition
    let use: MapUse
}

private final class MapCalls: SyntaxVisitor {
    var candidates = [MapCandidate]()

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
              member.declName.baseName.text == "map", let use = discardContext(of: node) else {
            return .visitChildren
        }
        candidates.append(MapCandidate(
            call: node, position: member.declName.positionAfterSkippingLeadingTrivia, use: use
        ))
        return .visitChildren
    }

    private func discardContext(of call: FunctionCallExprSyntax) -> MapUse? {
        var expression = Syntax(call)
        while let parent = expression.parent {
            if parent.is(TryExprSyntax.self) || parent.is(AwaitExprSyntax.self) {
                expression = parent
            } else if parent.is(LabeledExprSyntax.self), let elements = parent.parent?.as(LabeledExprListSyntax.self),
                      elements.count == 1, let tuple = elements.parent?.as(TupleExprSyntax.self) {
                expression = Syntax(tuple)
            } else if let assignment = parent.as(InfixOperatorExprSyntax.self),
                      assignment.operator.is(AssignmentExprSyntax.self), assignment.rightOperand.id == expression.id,
                      assignment.leftOperand.is(DiscardAssignmentExprSyntax.self) {
                return .discarded
            } else if parent.is(InitializerClauseSyntax.self),
                      let binding = parent.parent?.as(PatternBindingSyntax.self),
                      binding.typeAnnotation == nil, binding.pattern.is(WildcardPatternSyntax.self) {
                return .discarded
            } else {
                return parent.is(CodeBlockItemSyntax.self) ? .statement : nil
            }
        }
        return nil
    }
}
