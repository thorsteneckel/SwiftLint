import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct PublicResultDocumentationRule: AnalyzerRule {
    var configuration = PublicResultDocumentationConfiguration()

    static let description = RuleDescription(
        identifier: "public_result_documentation",
        name: "Public Result Documentation",
        description: "Describe the declared result of a documented public API when it returns a value",
        rationale: """
            Enable this profile on public APIs where clients need a description of a function's result.
            A documented function with an explicit result type should describe the returned value. A Returns
            field on an explicitly declared Void result is misleading. Swift.Never, initializers, inherited
            contracts, inaccessible owners and signatures the compiler cannot resolve are excluded.

            The analyzer reads the compiler's rendered documentation and canonical function type. For external
            documentation, list generated DocC symbol JSON pages under `external_symbol_pages` using absolute
            paths or paths relative to SwiftLint's working directory. For overloads that intentionally share a
            result description, list the qualified path such as `Client.Store.value(_:)` under
            `shared_overload_families`. A documented result on a public overload of that family in the same
            source file then applies to its siblings. The missing_docs rule handles entirely undocumented APIs.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            "/// - Returns: The available count.\npublic func count() -> Int { 4 }",
            "/// Stops the process.\npublic func stop() -> Never { fatalError() }",
        ]),
        triggeringExamples: #examples([
            "/// Counts the items.\npublic func ↓count() -> Int { 4 }",
            "/// - Returns: A token.\npublic func ↓reset() -> Void {}",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let docs = CompiledDocComment.attached(in: file).filter {
            $0.name.parent?.as(FunctionDeclSyntax.self)?.signature.returnClause != nil
        }
        guard !docs.isEmpty, let external = ExternalDocCSymbolPages(paths: configuration.externalSymbolPages)
        else { return [] }
        let visibility = PublicDocCVisibility(path: path, arguments: compilerArguments)
        let functions = docs.compactMap { doc -> DocumentedResult? in
            guard let symbol = ResolvedSymbolPath(at: doc.name, in: path, compilerArguments: compilerArguments),
                  symbol.isIndependentDeclarationAtToken, visibility.isPublicDeclaration(doc.name),
                  let markup = doc.markup(in: path, arguments: compilerArguments),
                  let result = Self.resultType(doc.name, in: path, arguments: compilerArguments) else { return nil }
            let section = markup.range(of: #"<ResultDiscussion>[\s\S]*?</ResultDiscussion>"#,
                                       options: .regularExpression)
            let hasField = section != nil || external.content[symbol.preciseIdentifier] == .returnValue
            let hasDescription = external.content[symbol.preciseIdentifier] == .returnValue || section.map {
                !markup[$0].replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } == true
            return DocumentedResult(token: doc.name, family: symbol.components.joined(separator: "."), result: result,
                                    hasField: hasField, hasDescription: hasDescription)
        }
        let shared = Set(functions.filter { $0.hasDescription && $0.result == .value }.map(\.family))
            .intersection(configuration.sharedOverloadFamilies)
        return functions.compactMap { function in
            let reason: String
            switch function.result {
            case .value where !function.hasDescription && !shared.contains(function.family):
                reason = "Describe the value returned by this public function"
            case .void where function.hasField:
                reason = "Review the Returns field for this public function with an explicit Void result"
            default: return nil
            }
            let location = Location(file: file, position: function.token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private extension PublicResultDocumentationRule {
    enum ResultKind { case void, value }

    struct DocumentedResult {
        let token: TokenSyntax
        let family: String
        let result: ResultKind
        let hasField: Bool
        let hasDescription: Bool
    }

    static func resultType(_ name: TokenSyntax, in path: URL, arguments: [String]) -> ResultKind? {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia.utf8Offset),
            arguments: arguments
        )
        guard let info = try? request.sendIfNotDisabled(), let mangled = info["key.typeusr"] as? String else {
            return nil
        }
        let demangle = Request.customRequest(request: [
            "key.request": UID("source.request.demangle"),
            "key.names": [mangled],
        ])
        guard let response = try? demangle.sendIfNotDisabled(),
              let results = response["key.results"] as? [[String: any SourceKitRepresentable]],
              let signature = results.onlyElement?["key.name"] as? String, !signature.isEmpty else { return nil }
        let source = Parser.parse(source: "typealias Signature = " + signature)
        guard !source.hasError, let alias = source.statements.onlyElement?.item.as(TypeAliasDeclSyntax.self),
              let function = alias.initializer.value.as(FunctionTypeSyntax.self) else { return nil }
        let result = function.returnClause.type
        if result.trimmedDescription == "Swift.Never" {
            return nil
        }
        return result.as(TupleTypeSyntax.self)?.elements.isEmpty == true ? .void : .value
    }
}
