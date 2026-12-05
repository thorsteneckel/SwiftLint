import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftSyntax

struct InconsistentHashableFieldsRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "inconsistent_hashable_fields",
        name: "Inconsistent Hashable Fields",
        description: "Equal values must feed equal components into their hasher",
        rationale: """
            A dictionary or set can miss an equal value when equality ignores an independent stored field
            but hashing includes it. Likewise, case-normalized strings must not be hashed as their original
            spelling. Check simple scalar structs with direct equality comparisons and either standard
            combine calls or compiler-synthesized hashing. A custom initializer or helper may enforce
            stronger invariants and requires separate review.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "struct Key: Hashable { let id: Int; let label: String }",
            """
            struct Key: Hashable {
                let id: Int, note: String
                static func == (a: Key, b: Key) -> Bool { a.id == b.id }
                func hash(into h: inout Hasher) { h.combine(id) }
            }
            """,
        ]),
        triggeringExamples: #examples([
            """
            struct Key: Hashable {
                let id: Int, ↓note: String
                static func == (a: Key, b: Key) -> Bool { a.id == b.id }
            }
            """,
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path, let tree = file.foldedSyntaxTree else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = HashableFieldAnalysis.Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        let context = HashableFieldAnalysis.Context(path: path, args: compilerArguments)
        return visitor.candidates.flatMap { type -> [StyleViolation] in
            guard let audit = HashableFieldAnalysis.Fields(type, context: context),
                  let components = audit.hashed(in: file.contents, type: type, context: context)
            else { return [] }
            var reported = Set<String>()
            return components.compactMap { component in
                let equal = audit.equal[component.usr, default: []]
                guard equal.isEmpty || (component.form == .raw && !equal.contains(.raw)),
                      reported.insert(component.usr).inserted else { return nil }
                let location = Location(file: file, position: component.token.positionAfterSkippingLeadingTrivia)
                let field = component.token.text
                let reason = equal.isEmpty
                    ? "Hashing includes `\(field)` even though equality ignores this independent stored field"
                    : "Hashing uses the raw spelling of `\(field)` while equality compares its normalized spelling"
                return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                      location: location, reason: reason)
            }
        }
    }
}

private extension HashableFieldAnalysis.Fields {
    func hashed(
        in source: String, type: StructDeclSyntax, context: HashableFieldAnalysis.Context
    ) -> [HashableFieldAnalysis.Component]? {
        if hash != nil {
            return manuallyHashed(context: context)
        }
        guard isSynthesized(in: source, type: type, context: context) else { return nil }
        return stored.map { HashableFieldAnalysis.Component(token: $0.value, usr: $0.key, form: .raw) }
            .sorted { $0.token.position < $1.token.position }
    }

    func isSynthesized(in source: String, type: StructDeclSyntax, context: HashableFieldAnalysis.Context) -> Bool {
        let offset = type.memberBlock.rightBrace.positionAfterSkippingLeadingTrivia.utf8Offset
        var bytes = Array(source.utf8)
        guard offset <= bytes.count else { return false }
        let id = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let prefix = "\nprivate func _swiftLint\(id)(_ h: inout Swift.Hasher) { self."
        let middle = "hash(into: &h); _ = self."
        bytes.insert(contentsOf: (prefix + middle + "hashValue }\n").utf8, at: offset)
        guard let revised = String(bytes: bytes, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(
            revised, replacing: context.path, compilerArguments: context.args
        ) { url, args in
            let overlay = HashableFieldAnalysis.Context(path: url, args: args)
            let start = offset + prefix.utf8.count
            return [(start, "s:SH4hash4intoys6HasherVz_tF"), (start + middle.utf8.count, "s:SH9hashValueSivp")]
                .allSatisfy { position, usr in
                    let token = TokenSyntax.identifier("", leadingTrivia: .spaces(position))
                    return overlay.symbol(token)?.value["key.is_synthesized"]?.isEqualTo(true) == true &&
                        overlay.isWitness(token, of: usr)
                }
        }
    }
}
