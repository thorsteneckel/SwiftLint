import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct RedundantSortedArrayRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "redundant_sorted_array",
        name: "Redundant Sorted Array",
        description: "Use the array returned by sorting directly when its type and ordering are preserved",
        rationale: """
            Swift's sorted methods already return an array. A second array initializer can be removed when the
            compiler selects the same sort and array type. For standard integers, directly sorting in descending
            order also avoids reversing and materializing the ascending sort. A reversed collection view has a
            different type. Other elements can have distinguishable values that compare equal, and reversing
            would reverse their original order. The analyzer type-checks the proposed expression.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            "func view(_ xs: [Int]) -> ReversedCollection<[Int]> { xs.sorted().reversed() }",
            "func ranks(_ xs: [Double]) -> [Double] { Array(xs.sorted().reversed()) }",
        ]),
        triggeringExamples: #examples([
            "func ranks(_ xs: Set<Int>) -> [Int] { ↓Array(xs.sorted()) }",
            "func ranks(_ xs: [Int]) -> [Int] { xs.sorted().↓reversed() }",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = Visitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let arrays = StandardArrayInitializers.positions(in: file, path: path, compilerArguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        var reported = Set<AbsolutePosition>()
        return finder.candidates.compactMap { candidate in
            let sort = candidate.sortedMember.positionAfterSkippingLeadingTrivia
            if let wrapper = candidate.wrapper, !arrays.contains(wrapper) {
                return nil
            }
            guard !reported.contains(sort), let array = types[candidate.outer], array.hasPrefix("Swift.Array<"),
                  types[candidate.sortedCall] == array,
                  candidate.isEquivalent(array: array, bytes: bytes, path: path, arguments: compilerArguments)
            else { return nil }
            reported.insert(sort)
            let reason = candidate.reversedMember == nil ? "Use the array returned by sorted directly" :
                "Sort the integer sequence in descending order directly with sorted(by: >)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.position), reason: reason)
        }
    }
}

private extension RedundantSortedArrayRule {
    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard !node.hasError else { return .visitChildren }
            if node.trailingClosure == nil, let argument = node.arguments.onlyElement, argument.label == nil,
               let value = argument.expression.as(FunctionCallExprSyntax.self),
               let wrapper = initializerPosition(node.calledExpression),
               let candidate = Candidate(node, value, wrapper) {
                candidates.append(candidate)
            } else if let candidate = Candidate(node, node, nil), candidate.reversedMember != nil {
                candidates.append(candidate)
            }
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

    struct Candidate {
        let outer: FunctionCallExprSyntax
        let value: FunctionCallExprSyntax
        let wrapper: AbsolutePosition?
        let sortedCall: FunctionCallExprSyntax
        let sortedMember: TokenSyntax
        let reversedMember: TokenSyntax?
        let position: AbsolutePosition

        init?(_ outer: FunctionCallExprSyntax, _ value: FunctionCallExprSyntax, _ wrapper: AbsolutePosition?) {
            guard let member = value.calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
            self.outer = outer
            self.value = value
            self.wrapper = wrapper
            position = wrapper ?? member.declName.positionAfterSkippingLeadingTrivia
            switch member.declName.baseName.text {
            case "sorted" where wrapper != nil:
                sortedCall = value
                sortedMember = member.declName.baseName
                reversedMember = nil
            case "reversed" where value.arguments.isEmpty && value.trailingClosure == nil:
                guard let sorted = member.base?.as(FunctionCallExprSyntax.self),
                      sorted.arguments.isEmpty, sorted.trailingClosure == nil,
                      let sort = sorted.calledExpression.as(MemberAccessExprSyntax.self),
                      sort.declName.baseName.text == "sorted" else { return nil }
                sortedCall = sorted
                sortedMember = sort.declName.baseName
                reversedMember = member.declName.baseName
            default:
                return nil
            }
        }

        func isEquivalent(array: String, bytes: [UInt8], path: URL, arguments: [String]) -> Bool {
            let sortOffset = sortedMember.positionAfterSkippingLeadingTrivia.utf8Offset
            guard let original = systemSymbol(at: sortOffset, path: path, arguments: arguments),
                  ["sorted()", "sorted(by:)"].contains(original) else { return false }
            if let reversedMember {
                let offset = reversedMember.positionAfterSkippingLeadingTrivia.utf8Offset
                guard original == "sorted()", Self.integerArrays.contains(array),
                      systemSymbol(at: offset, path: path, arguments: arguments) == "reversed()"
                else { return false }
            }
            guard let text = proposedSource(bytes) else { return false }
            return SourceKitEditorPreview.verify(text, replacing: path, compilerArguments: arguments) { file, args in
                let proposed = SourceKitExpressionTypes(file: file, compilerArguments: args)
                guard proposed[value] == array else { return false }
                let selected = systemSymbol(at: sortOffset, path: file, arguments: args)
                if reversedMember == nil {
                    return selected == original
                }
                let operatorOffset = sortedMember.endPositionBeforeTrailingTrivia.utf8Offset + "(by: ".utf8.count
                return selected == "sorted(by:)" && systemSymbol(at: operatorOffset, path: file, arguments: args) ==
                    ">(_:_:)"
            }
        }

        private static let integerArrays = Set([
            "Int",
            "UInt",
            "Int8",
            "UInt8",
            "Int16",
            "UInt16",
            "Int32",
            "UInt32",
            "Int64",
            "UInt64",
            "Int128",
            "UInt128",
        ].map { "Swift.Array<Swift.\($0)>" })

        private func proposedSource(_ bytes: [UInt8]) -> String? {
            let start = outer.positionAfterSkippingLeadingTrivia.utf8Offset
            let end = outer.endPositionBeforeTrailingTrivia.utf8Offset
            let innerStart = value.positionAfterSkippingLeadingTrivia.utf8Offset
            let innerEnd = value.endPositionBeforeTrailingTrivia.utf8Offset
            guard start <= innerStart, innerEnd <= end, end <= bytes.count else { return nil }
            var preview = bytes
            // Preserve the inner expression's byte range for the type query in the virtual editor.
            preview.replaceSubrange(start..<innerStart, with: repeatElement(32, count: innerStart - start))
            preview.replaceSubrange(innerEnd..<end, with: repeatElement(32, count: end - innerEnd))
            if reversedMember != nil {
                let suffixStart = sortedMember.endPositionBeforeTrailingTrivia.utf8Offset
                let prefix = "(by: >".utf8
                guard innerEnd - suffixStart > prefix.count else { return nil }
                preview.replaceSubrange(suffixStart..<innerEnd, with: repeatElement(32, count: innerEnd - suffixStart))
                preview.replaceSubrange(suffixStart..<(suffixStart + prefix.count), with: prefix)
                preview[innerEnd - 1] = 41  // ")"
            }
            return String(bytes: preview, encoding: .utf8)
        }

        private func systemSymbol(at offset: Int, path: URL, arguments: [String]) -> String? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(offset), arguments: arguments
            )
            guard let info = try? request.sendIfNotDisabled(), info["key.is_system"]?.isEqualTo(true) == true,
                  info["key.modulename"] as? String == "Swift" else { return nil }
            return info["key.name"] as? String
        }
    }
}
