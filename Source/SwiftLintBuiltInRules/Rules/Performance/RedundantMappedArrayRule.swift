import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantMappedArrayRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_mapped_array",
        name: "Redundant Mapped Array",
        description: "Use the array returned by map directly when its type and transformation stay the same",
        rationale: """
            Eager standard-library map on an array, set, dictionary or range already produces an array. This
            analyzer resolves the initializer and map, then type-checks the original transform without the outer
            Array initializer. It preserves lazy views, custom sequences and overloads, and element types that
            depend on the constructor's context.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func copy(_ xs: [Int]) -> [Int] { Array(xs.lazy.map { $0 + 1 }) }",
            "func copy(_ xs: [Int]) { let wide = Array<Any>(xs.map { $0 + 1 }); _ = wide }",
        ]),
        triggeringExamples: #examples([
            "func copy(_ xs: [Int]) -> [Int] { ↓Array(xs.map { $0 + 1 }) }",
            "func copy(_ xs: [String]) -> [Int] { ↓[Int](xs.map(\\.count)) }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = MappedArrayFinder(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let arrays = StandardArrayInitializers.positions(in: file, path: path, compilerArguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard arrays.contains(candidate.position),
                  candidate.preservesMap(types: types, bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.position))
        }
    }
}

private struct MappedArray {
    let outer: FunctionCallExprSyntax
    let argument: ExprSyntax
    let map: FunctionCallExprSyntax
    let member: MemberAccessExprSyntax
    let receiver: ExprSyntax
    let position: AbsolutePosition

    private static let collections = [
        "Swift.Array<",
        "Swift.ArraySlice<",
        "Swift.ContiguousArray<",
        "Swift.Set<",
        "Swift.Dictionary<",
        "Swift.Range<",
        "Swift.ClosedRange<",
    ]

    func preservesMap(types: SourceKitExpressionTypes, bytes: [UInt8], path: URL, args: [String]) -> Bool {
        guard let array = types[outer], array.hasPrefix("Swift.Array<"), types[map] == array,
              let source = types[receiver], Self.collections.contains(where: source.hasPrefix),
              let function = types[map.calledExpression], let selected = mapSymbol(path: path, args: args),
              let text = withoutInitializer(bytes) else { return false }
        return SourceKitEditorPreview.verify(text, replacing: path, compilerArguments: args) { file, arguments in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: arguments)
            return revised[map] == array && revised[receiver] == source && revised[map.calledExpression] == function &&
                mapSymbol(path: file, args: arguments) == selected
        }
    }

    private func withoutInitializer(_ bytes: [UInt8]) -> String? {
        let start = outer.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = outer.endPositionBeforeTrailingTrivia.utf8Offset
        let innerStart = argument.positionAfterSkippingLeadingTrivia.utf8Offset
        let innerEnd = argument.endPositionBeforeTrailingTrivia.utf8Offset
        guard start <= innerStart, innerEnd <= end, end <= bytes.count else { return nil }
        var preview = bytes
        // Keep byte ranges inside map stable for the compiler queries, including its original try expression.
        preview.replaceSubrange(start..<innerStart, with: repeatElement(32, count: innerStart - start))
        preview.replaceSubrange(innerEnd..<end, with: repeatElement(32, count: end - innerEnd))
        return String(bytes: preview, encoding: .utf8)
    }

    private func mapSymbol(path: URL, args: [String]) -> String? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(member.declName.positionAfterSkippingLeadingTrivia), arguments: args
        )
        guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
              info["key.modulename"] as? String == "Swift", info["key.name"] as? String == "map(_:)"
        else { return nil }
        return info["key.usr"] as? String
    }
}

private final class MappedArrayFinder: SyntaxVisitor {
    var candidates = [MappedArray]()

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
              argument.label == nil else { return }
        let expression = argument.expression.as(TryExprSyntax.self)?.expression ?? argument.expression
        guard let map = expression.as(FunctionCallExprSyntax.self),
              let member = map.calledExpression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "map",
              let receiver = member.base, let position = initializerPosition(node.calledExpression) else { return }
        candidates.append(MappedArray(outer: node, argument: argument.expression, map: map,
                                      member: member, receiver: receiver, position: position))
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
