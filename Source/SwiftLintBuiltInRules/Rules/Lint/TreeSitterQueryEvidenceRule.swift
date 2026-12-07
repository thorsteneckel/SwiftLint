import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct TreeSitterQueryEvidenceRule: AnalyzerRule {
    var configuration = TreeSitterQueryEvidenceConfiguration()

    static let description = RuleDescription(
        identifier: "tree_sitter_query_evidence",
        name: "Tree-sitter Query Evidence",
        description: "Report invalid constant Tree-sitter queries using a separately produced evidence file",
        rationale: """
            An operator must run the separate pinned validator and configure the resulting project-controlled
            evidence file, grammar and runtime revisions, ABI, and declaration USRs. The configured grammar factory
            is an explicit project contract: it must identify the same grammar revision as the evidence. SwiftLint
            reads evidence as data and never starts the validator or loads a grammar library. Missing, stale,
            ambiguous or malformed evidence is unverified. Only direct Query(language: Language(language:
            factory()), data: Data("...".utf8)) calls with resolved configured declarations and single-line literal
            query strings are checked. Normal and raw string escapes are mapped to Swift source bytes. Interpolation,
            multiline literals and dynamic language values remain unverified. For valid evidence, a complete
            alternation of simple named nodes with identical optional simple captures is checked for duplicates.
            Predicates are excluded.
            """,
        kind: .lint,
        nonTriggeringExamples: [],
        triggeringExamples: [],
        requiresFileOnDisk: true
    )

    // Keep evidence verification and the two diagnostic paths together.
    // swiftlint:disable:next function_body_length
    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard !configuration.evidencePath.isEmpty, !configuration.grammar.isEmpty,
              !configuration.grammarRevision.isEmpty, !configuration.runtimeRevision.isEmpty,
              configuration.grammarABI > 0, !configuration.queryInitializerUSR.isEmpty,
              !configuration.languageInitializerUSR.isEmpty, !configuration.grammarFactoryUSR.isEmpty,
              !configuration.dataInitializerUSR.isEmpty,
              let data = TreeSitterEvidenceFile.read(
                from: URL(fileURLWithPath: configuration.evidencePath, relativeTo: .cwd)
              ),
              let evidence = try? JSONDecoder().decode(TreeSitterEvidence.self, from: data) else {
            Issue.genericWarning(
                "tree_sitter_query_evidence: evidence or configuration unavailable; queries unverified"
            ).print()
            return []
        }
        func matches(_ position: AbsolutePosition, _ usr: String, module: String?) -> Bool {
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(position), arguments: compilerArguments
            )
            guard let response = try? request.sendIfNotDisabled() else {
                Issue.missingCursorInfo(path: path, ruleID: Self.identifier).print()
                return false
            }
            let info = SourceKittenDictionary(response)
            return ([info] + info.secondarySymbols).contains { symbol in
                (symbol.value["key.usr"] as? String) == usr &&
                    (module == nil || symbol.moduleName?.split(separator: ".").first == Substring(module!))
            }
        }
        let visitor = TreeSitterEvidenceCandidateVisitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        return visitor.candidates.compactMap { candidate in
            guard matches(candidate.query, configuration.queryInitializerUSR, module: "SwiftTreeSitter"),
                  matches(candidate.language, configuration.languageInitializerUSR, module: "SwiftTreeSitter"),
                  matches(candidate.factory, configuration.grammarFactoryUSR, module: nil),
                  matches(candidate.dataInitializer, configuration.dataInitializerUSR, module: nil) else { return nil }
            let result = evidence.result(for: candidate.literal.data, grammar: configuration.grammar,
                                         grammarRevision: configuration.grammarRevision,
                                         runtimeRevision: configuration.runtimeRevision, abi: configuration.grammarABI)
            let offset: Int
            switch result {
            case let .invalidNode(value), let .invalidField(value): offset = value
            case .valid:
                guard let duplicate = TreeSitterDuplicateAlternatives.firstDuplicateOffset(in: candidate.literal.data),
                      candidate.literal.sourceOffsets.indices.contains(duplicate) else { return nil }
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: Location(file: file, byteOffset: ByteCount(
                                        candidate.sourceStart + candidate.literal.sourceOffsets[duplicate]
                                      )), reason: "Review duplicate Tree-sitter query alternative")
            case .unverified:
                Issue.genericWarning(
                    "tree_sitter_query_evidence: no matching unambiguous record; query unverified"
                ).print()
                return nil
            }
            guard candidate.literal.sourceOffsets.indices.contains(offset) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, byteOffset: ByteCount(
                                    candidate.sourceStart + candidate.literal.sourceOffsets[offset]
                                  )))
        }
    }
}

final class TreeSitterEvidenceCandidateVisitor: SyntaxVisitor {
    struct Candidate {
        let query: AbsolutePosition
        let language: AbsolutePosition
        let factory: AbsolutePosition
        let dataInitializer: AbsolutePosition
        let sourceStart: Int
        let literal: TreeSitterLiteralBytes
    }

    var candidates: [Candidate] = []

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard let query = node.calledExpression.as(DeclReferenceExprSyntax.self), query.baseName.text == "Query",
              node.arguments.count == 2, let languageArg = node.arguments.first, languageArg.label?.text == "language",
              let languageCall = languageArg.expression.as(FunctionCallExprSyntax.self),
              let language = languageCall.calledExpression.as(DeclReferenceExprSyntax.self),
              language.baseName.text == "Language",
              let factoryArg = languageCall.arguments.onlyElement, factoryArg.label?.text == "language",
              let factoryCall = factoryArg.expression.as(FunctionCallExprSyntax.self), factoryCall.arguments.isEmpty,
              let factory = factoryCall.calledExpression.as(DeclReferenceExprSyntax.self),
              let dataArg = node.arguments.last, dataArg.label?.text == "data",
              let dataCall = dataArg.expression.as(FunctionCallExprSyntax.self),
              let dataInitializer = dataCall.calledExpression.as(DeclReferenceExprSyntax.self),
              dataInitializer.baseName.text == "Data", let bytesArg = dataCall.arguments.onlyElement,
              bytesArg.label == nil, let utf8 = bytesArg.expression.as(MemberAccessExprSyntax.self),
              utf8.declName.baseName.text == "utf8", let string = utf8.base?.as(StringLiteralExprSyntax.self),
              let mapped = mappedLiteral(string) else { return }
        candidates.append(Candidate(query: query.positionAfterSkippingLeadingTrivia,
                                    language: language.positionAfterSkippingLeadingTrivia,
                                    factory: factory.positionAfterSkippingLeadingTrivia,
                                    dataInitializer: dataInitializer.positionAfterSkippingLeadingTrivia,
                                    sourceStart: mapped.start, literal: mapped.literal))
    }

    private func mappedLiteral(_ string: StringLiteralExprSyntax) -> (start: Int, literal: TreeSitterLiteralBytes)? {
        guard string.openingQuote.text == "\"" else { return nil }
        let segments = string.segments.compactMap { $0.as(StringSegmentSyntax.self) }
        guard segments.count == string.segments.count, let first = segments.first else { return nil }
        var expected = first.content.positionAfterSkippingLeadingTrivia.utf8Offset
        var source = ""
        for segment in segments {
            guard segment.content.positionAfterSkippingLeadingTrivia.utf8Offset == expected else { return nil }
            source += segment.content.text
            expected += segment.content.text.utf8.count
        }
        guard !source.contains("\n"),
              let literal = TreeSitterLiteralBytes(source, rawPounds: string.openingPounds?.text.count ?? 0)
        else { return nil }
        return (first.content.positionAfterSkippingLeadingTrivia.utf8Offset, literal)
    }
}
