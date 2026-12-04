import SwiftLintCore
import SwiftSyntax

struct CatalogFormatArgumentsRule: AnalyzerRule {
    var configuration = CatalogFormatArgumentsConfiguration()

    static let description = RuleDescription(
        identifier: "catalog_format_arguments",
        name: "Catalog Format Arguments",
        description: "Match Foundation format arguments to translated formats in the project's Apple string catalogs",
        rationale: """
            List the main bundle's .xcstrings files in `catalogs` using absolute paths or paths relative to
            SwiftLint's working directory. Scope the configuration to the target that owns those resources.
            A catalog filename selects its localization table. A duplicated table name is ambiguous.

            The analyzer follows direct Foundation main-bundle lookups, literal keys, immutable bindings and
            two literal alternatives. For translated string units it checks the required CVarArg slots, numbered
            positions, width/precision arguments and known target-dependent types. A lookup can be valid in one
            language and fail in another. The diagnostic names the first known mismatch at that call.

            Complex plural substitutions, arbitrary runtime keys, custom bundles, unreadable catalogs and
            argument arrays of unknown contents need their own resource or integration checks.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard configuration.catalogs.isNotEmpty, let path = file.path, let tree = file.foldedSyntaxTree
        else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = CatalogFormatCall.Visitor(viewMode: .sourceAccurate)
        visitor.walk(tree)
        guard !visitor.candidates.isEmpty else { return [] }
        let context = CatalogFormatCall.Context(path: path, arguments: compilerArguments, constants: visitor.constants)
        let calls = visitor.candidates.compactMap { CatalogFormatCall($0, context: context) }
        guard !calls.isEmpty else { return [] }
        let tables = FormatStringCatalog.tables(at: configuration.catalogs, named: Set(calls.map(\.table)))
        guard !tables.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let abi = FoundationFormatArgumentTypes(compilerArguments: compilerArguments)
        return calls.compactMap { call in
            guard let catalog = tables[call.table] else { return nil }
            for key in call.keys {
                guard let languages = catalog.strings[key]?.localizations else { continue }
                for (language, unit) in languages.sorted(by: { $0.key < $1.key }) {
                    guard let text = unit.format,
                          let issue = Self.mismatch(text, call: call, types: types, abi: abi, context: context)
                    else { continue }
                    let reason = "The \(language) format for `\(key)` in \(call.table) \(issue)"
                    return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                          location: Location(file: file, position: call.position), reason: reason)
                }
            }
            return nil
        }
    }

    private static func mismatch(
        _ text: String,
        call: CatalogFormatCall,
        types: SourceKitExpressionTypes,
        abi: FoundationFormatArgumentTypes,
        context: CatalogFormatCall.Context
    ) -> String? {
        if FoundationFormatString.argumentLayout(in: text)?.positioning == .mixed {
            return "mixes numbered and sequential argument positions"
        }
        guard let format = FoundationFormatString(text) else { return nil }
        let expected = format.arguments.map(\.position).max() ?? 0
        guard expected == call.values.count else {
            return "requires \(expected) arguments; this call supplies \(call.values.count)"
        }
        for arg in format.arguments {
            let type = types.formatArgumentType(of: call.values[arg.position - 1], in: context.path,
                                                arguments: context.arguments)
            if let type, abi.isIncompatible(type, with: arg) {
                return "expects a different type in position \(arg.position) for %\(arg.length)\(arg.conversion)"
            }
        }
        return nil
    }
}
