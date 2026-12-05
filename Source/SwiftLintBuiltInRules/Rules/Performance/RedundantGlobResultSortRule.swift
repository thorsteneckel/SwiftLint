import Foundation
import SwiftLintCore
import SwiftSyntax

struct RedundantGlobResultSortRule: AnalyzerRule {
    var configuration = RedundantGlobResultSortConfiguration()

    private static let exampleConfig = ["glob_sources": ["main.Paths.glob(_:)": "main.Files.matches(_:flags:)"]]
    private static let example = """
        enum Files { static func matches(_ pattern: String, flags: Int32) -> [String] { [pattern] } }
        enum Paths { static func glob(_ pattern: String) -> [String] { Files.matches(pattern, flags: 0).sorted() } }
        """

    static let description = RuleDescription(
        identifier: "redundant_glob_result_sort",
        name: "Redundant Glob Result Sort",
        description: "Avoid sorting a glob result twice with the same Swift string ordering",
        rationale: """
            Configure `glob_sources` as a mapping from a fully qualified wrapper to its single-pattern
            glob collector, for example `App.Paths.glob(_:)` to `App.Files.matches(_:flags:)`. The wrapper
            must be a same-file global or static function that forwards its sole string parameter,
            passes literal zero for `flags`, and returns that one collection sorted by Swift's default
            `String` ordering.

            A raw POSIX glob can use locale-dependent collation. A directory listing, custom comparator
            or combined sequence may also have a different order. The analyzer checks both actual Swift
            sort calls before reporting the caller's second sort.
            """,
        kind: .performance,
        nonTriggeringExamples: [
            (example + "\nlet files = Paths.glob(\"*\")").asExample(configuration: exampleConfig),
        ],
        triggeringExamples: [
            (example + "\nlet files = Paths.glob(\"*\").↓sorted()").asExample(configuration: exampleConfig),
        ],
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        let sources = configuration.globSources.entries
        guard !sources.isEmpty, let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let visitor = Visitor(viewMode: .sourceAccurate)
        visitor.walk(file.syntaxTree)
        guard !visitor.definitions.isEmpty, !visitor.sorts.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        func resolve(_ token: TokenSyntax) -> ResolvedSymbolPath? {
            ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments)
        }
        var wrappers = [String: String]()
        for definition in visitor.definitions {
            guard types[definition.pattern] == "Swift.String", let wrapper = resolve(definition.name),
                  let expected = sources[wrapper.components.joined(separator: ".")],
                  let source = resolve(definition.sort.callee), source.components.joined(separator: ".") == expected,
                  let comparator = definition.sort.comparator(types: types, resolve: resolve)
            else { continue }
            wrappers[wrapper.preciseIdentifier] = comparator
        }
        guard !wrappers.isEmpty else { return [] }
        return visitor.sorts.compactMap { sort -> StyleViolation? in
            guard let wrapper = resolve(sort.callee), let comparator = wrappers[wrapper.preciseIdentifier],
                  sort.comparator(types: types, resolve: resolve) == comparator else { return nil }
            let location = Location(file: file, position: sort.method.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }

    private struct Sort {
        let call: FunctionCallExprSyntax
        let method: TokenSyntax
        let source: FunctionCallExprSyntax
        let callee: TokenSyntax

        init?(_ call: FunctionCallExprSyntax) {
            guard call.arguments.isEmpty, call.trailingClosure == nil,
                  let member = call.calledExpression.as(MemberAccessExprSyntax.self),
                  member.declName.baseName.text == "sorted", let source = member.base?.as(FunctionCallExprSyntax.self),
                  source.trailingClosure == nil,
                  let callee = source.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName ??
                    source.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return nil }
            self.call = call
            method = member.declName.baseName
            self.source = source
            self.callee = callee
        }

        func comparator(
            types: SourceKitExpressionTypes, resolve: (TokenSyntax) -> ResolvedSymbolPath?
        ) -> String? {
            guard types[call] == "Swift.Array<Swift.String>", types[source] == "Swift.Array<Swift.String>",
                  let symbol = resolve(method), symbol.components == ["Swift", "Array", "sorted()"] else { return nil }
            return symbol.preciseIdentifier
        }
    }

    private final class Visitor: SyntaxVisitor {
        var definitions = [(name: TokenSyntax, pattern: DeclReferenceExprSyntax, sort: Sort)]()
        var sorts = [Sort]()

        override func visitPost(_ node: FunctionCallExprSyntax) {
            if let sort = Sort(node) {
                sorts.append(sort)
            }
        }

        override func visitPost(_ node: FunctionDeclSyntax) {
            guard node.parent?.parent?.parent?.is(SourceFileSyntax.self) == true ||
                node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.static) }),
                  !node.modifiers.contains(where: { $0.name.tokenKind == .keyword(.dynamic) }),
                  let parameter = node.signature.parameterClause.parameters.onlyElement,
                  ["String", "Swift.String"].contains(parameter.type.trimmedDescription),
                  let item = node.body?.statements.onlyElement?.item,
                  let call = item.as(FunctionCallExprSyntax.self) ?? item.as(ReturnStmtSyntax.self)?.expression?
                    .as(FunctionCallExprSyntax.self),
                  let sort = Sort(call), sort.source.arguments.count == 2,
                  let first = sort.source.arguments.first?.expression.as(DeclReferenceExprSyntax.self),
                  first.baseName.text == (parameter.secondName ?? parameter.firstName).text,
                  let flags = sort.source.arguments.last, flags.label?.text == "flags",
                  flags.expression.as(IntegerLiteralExprSyntax.self)?.literal.text == "0" else { return }
            definitions.append((node.name, first, sort))
        }
    }
}
