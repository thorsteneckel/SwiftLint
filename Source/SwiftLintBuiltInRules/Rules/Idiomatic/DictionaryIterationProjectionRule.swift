import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct DictionaryIterationProjectionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "dictionary_iteration_projection",
        name: "Dictionary Iteration Projection",
        description: "Iterate over a dictionary's keys or values when the other component is explicitly discarded",
        rationale: """
            A dictionary's keys and values each follow the encounter order of its entries. The analyzer
            checks immutable local dictionaries and ordinary parameters, preserving loop filters. It
            resolves the proposed member in the original compilation context to exclude project-specific
            implementations with different ordering or behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func f(_ pairs: [(Int, Int)]) { for (k, _) in pairs { print(k) } }",
            "func f(_ d: [Int: Int]) { for (k, v) in d { print(k, v) } }",
        ]),
        triggeringExamples: #examples([
            "func f(_ d: [Int: Int]) { for ↓(k, _) in d { print(k) } }",
            "func f(_ d: [Int: Int]) { for ↓(_, v) in d where v > 0 { print(v) } }",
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
        let contents = Array(file.contents.utf8)
        return visitor.candidates.compactMap { candidate in
            guard types[candidate.reference]?.hasPrefix("Swift.Dictionary<") == true,
                  candidate.isImmutable(in: file, path: path, arguments: compilerArguments),
                  candidate.resolvesProjection(contents: contents, path: path, arguments: compilerArguments)
            else { return nil }
            let location = Location(file: file, position: candidate.pattern.positionAfterSkippingLeadingTrivia)
            let projection = "\(candidate.reference.trimmedDescription).\(candidate.member)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Iterate over `\(projection)`")
        }
    }
}

private extension DictionaryIterationProjectionRule {
    struct Candidate {
        let pattern: TuplePatternSyntax
        let reference: DeclReferenceExprSyntax
        let member: String
        let kept: TokenSyntax

        func isImmutable(in file: SwiftLintFile, path: URL, arguments: [String]) -> Bool {
            let symbol = resolved(at: reference.positionAfterSkippingLeadingTrivia, path: path, arguments: arguments)
            guard symbol?.kind == "source.lang.swift.ref.var.local",
                  symbol?.value["key.filepath"]?.isEqualTo(path.filepath) == true, let offset = symbol?.offset,
                  let token = file.syntaxTree.token(at: AbsolutePosition(utf8Offset: offset.value))
            else { return false }
            if let parameter = token.parent?.as(FunctionParameterSyntax.self) {
                return parameter.attributes.isEmpty && parameter.modifiers.isEmpty &&
                    !parameter.type.tokens(viewMode: .sourceAccurate).contains { $0.tokenKind == .keyword(.inout) }
            }
            guard let binding = token.parent?.as(IdentifierPatternSyntax.self)?.parent?.as(PatternBindingSyntax.self),
                  binding.accessorBlock == nil, let declaration = binding.parent?.parent?.as(VariableDeclSyntax.self)
            else { return false }
            return declaration.bindingSpecifier.tokenKind == .keyword(.let) &&
                declaration.attributes.isEmpty && declaration.modifiers.isEmpty
        }

        func resolvesProjection(contents: [UInt8], path: URL, arguments: [String]) -> Bool {
            let insert = reference.endPositionBeforeTrailingTrivia.utf8Offset
            guard insert <= contents.count else { return false }
            var bytes = contents
            for token in pattern.tokens(viewMode: .sourceAccurate) where token.id != kept.id {
                let start = token.positionAfterSkippingLeadingTrivia.utf8Offset
                let range = start..<token.endPositionBeforeTrailingTrivia.utf8Offset
                guard range.upperBound <= insert else { return false }
                bytes.replaceSubrange(range, with: repeatElement(32, count: range.count))
            }
            bytes.insert(contentsOf: ".\(member)".utf8, at: insert)
            guard let source = String(bytes: bytes, encoding: .utf8) else { return false }
            return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: arguments) {
                let position = AbsolutePosition(utf8Offset: insert + 1)
                let usr = member == "keys" ? "s:SD4keysSD4KeysVyxq__Gvp" : "s:SD6valuesSD6ValuesVyxq__Gvp"
                return resolved(at: position, path: $0, arguments: $1)?.usr == usr
            }
        }

        private func resolved(
            at position: AbsolutePosition,
            path: URL,
            arguments: [String]
        ) -> SourceKittenDictionary? {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position.utf8Offset), arguments: arguments
            )
            return (try? request.sendIfNotDisabled()).map(SourceKittenDictionary.init)
        }
    }

    final class Visitor: SyntaxVisitor {
        var candidates = [Candidate]()

        override func visitPost(_ node: ForStmtSyntax) {
            guard node.tryKeyword == nil, node.awaitKeyword == nil, node.caseKeyword == nil, node.typeAnnotation == nil,
                  let pattern = node.pattern.as(TuplePatternSyntax.self), pattern.elements.count == 2,
                  let first = pattern.elements.first, let last = pattern.elements.last,
                  first.label == nil, last.label == nil,
                  let reference = node.sequence.as(DeclReferenceExprSyntax.self),
                  !pattern.tokens(viewMode: .sourceAccurate).contains(where: {
                      $0.leadingTrivia.containsComments || $0.trailingTrivia.containsComments
                  }) else { return }
            if let key = first.pattern.as(IdentifierPatternSyntax.self)?.identifier,
               last.pattern.is(WildcardPatternSyntax.self) {
                candidates.append(Candidate(pattern: pattern, reference: reference, member: "keys", kept: key))
            } else if let value = last.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                      first.pattern.is(WildcardPatternSyntax.self) {
                candidates.append(Candidate(pattern: pattern, reference: reference, member: "values", kept: value))
            }
        }
    }
}
