import Foundation
import SwiftLintCore
import SwiftSyntax

struct SingleElementAppendRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "single_element_append",
        name: "Single Element Append",
        description: "Append a single element directly instead of wrapping it in an array literal",
        rationale: """
            For a standard array, `values.append(contentsOf: [item])` can express the same operation as
            `values.append(item)`. The analyzer checks calls on named arrays. It resolves both method overloads
            and verifies that the argument expression keeps its type in the proposed call.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func add(_ values: inout [Int]) { values.append(contentsOf: [1, 2]) }",
            "func add(_ values: inout [Int]) { values.append(1) }",
            "func add(_ values: inout [Int]?) { values?.append(contentsOf: [1]) }",
        ]),
        triggeringExamples: #examples([
            "func add(_ values: inout [Int]) { values.↓append(contentsOf: [42]) }",
            "func add(_ values: inout [[Int]], item: [Int]) { values.↓append(contentsOf: [item]) }",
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
        let contents = Array(file.contents.utf8)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return visitor.candidates.compactMap { candidate in
            guard let arrayType = types[candidate.base], arrayType.hasPrefix("Swift.Array<"),
                  let elementType = types[candidate.element], candidate.member.refersToStandardLibrarySymbol(
                      named: "append(contentsOf:)", in: path, compilerArguments: compilerArguments
                  ), let source = candidate.removingWrapper(from: contents) else { return nil }
            let equivalent = SourceKitEditorPreview.verify(
                source, replacing: path, compilerArguments: compilerArguments
            ) {
                guard candidate.member.refersToStandardLibrarySymbol(named: "append(_:)", in: $0, compilerArguments: $1)
                else { return false }
                let proposed = SourceKitExpressionTypes(file: $0, compilerArguments: $1)
                return proposed[candidate.base] == arrayType && proposed[candidate.element] == elementType
            }
            guard equivalent else { return nil }
            let position = candidate.member.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension SingleElementAppendRule {
    struct Candidate {
        let member: TokenSyntax
        let base: DeclReferenceExprSyntax
        let element: ExprSyntax
        let wrapper: [TokenSyntax]

        func removingWrapper(from contents: [UInt8]) -> String? {
            var bytes = contents
            for token in wrapper {
                let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
                let range = start..<token.endPositionBeforeTrailingTrivia.utf8Offset
                guard range.upperBound <= bytes.count, bytes[range].elementsEqual(token.text.utf8) else { return nil }
                // Spaces keep the operand and method-token byte ranges unchanged for both SourceKit queries.
                bytes.replaceSubrange(range, with: repeatElement(32, count: range.count))
            }
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
                  let label = argument.label, label.text == "contentsOf", let colon = argument.colon,
                  let array = argument.expression.as(ArrayExprSyntax.self), let element = array.elements.onlyElement,
                  let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "append",
                  let base = member.base?.as(DeclReferenceExprSyntax.self) else { return }
            let wrapper = [label, colon, array.leftSquare, element.trailingComma, array.rightSquare].compactMap(\.self)
            candidates.append(Candidate(member: member.declName.baseName, base: base,
                                        element: element.expression, wrapper: wrapper))
        }
    }
}
