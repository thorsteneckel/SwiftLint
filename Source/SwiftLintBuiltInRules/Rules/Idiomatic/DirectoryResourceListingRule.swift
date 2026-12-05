import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct DirectoryResourceListingRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "directory_resource_listing",
        name: "Directory Resource Listing",
        description: "Use FileManager's URL listing for resource URLs from a resolved directory",
        rationale: """
            FileManager can list immediate child URLs and prefetch requested resource keys. This analyzer
            preserves sorting by filename or an explicitly unordered Set. It requests keys only when the
            original loop warms the same cached values, since prefetching can change later observations.
            On Darwin, path and URL listings handle symbolic-link roots and error details differently. The
            rule requires an explicitly resolved local directory and an error converted to nil with try?.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet names = try? FileManager.default.contentsOfDirectory(atPath: \"/tmp\")",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let root = URL(fileURLWithPath: "/tmp/example").resolvingSymlinksInPath()
            let children = try? ↓FileManager.default.contentsOfDirectory(atPath: root.path).sorted().map {
                root.appendingPathComponent($0)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        guard AppleCompilerTarget.matches(compilerArguments), let tree = file.foldedSyntaxTree else { return [] }
        let finder = ListingVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.resolves(symbols, constants: finder.constants, types: types),
                  candidate.resolvesListing(bytes: bytes, file: symbols) else { return nil }
            let keys = candidate.child.keys?.trimmedDescription ?? "[]"
            let order = candidate.sorted == nil ? "keep the surrounding Set" : "sort by lastPathComponent"
            let reason = "List child URLs with contentsOfDirectory(at:includingPropertiesForKeys:options:), " +
                "request \(keys) and \(order)"
            let position = candidate.map.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }
}

private extension DirectoryResourceList {
    func resolvesListing(bytes: [UInt8], file: FoundationFileSymbols) -> Bool {
        let start = map.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = map.endPositionBeforeTrailingTrivia.utf8Offset
        let keys = child.keys?.trimmedDescription ?? "[]"
        let sort = sorted == nil ? "" : ".sorted { $0.lastPathComponent < $1.lastPathComponent }"
        let replacement = manager.trimmedDescription + ".contentsOfDirectory(at: " + root.trimmedDescription +
            ", includingPropertiesForKeys: " + keys + ", options: [])" + sort
        guard end <= bytes.count,
              let call = Parser.parse(source: replacement).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = call.detached.with(\.leadingTrivia, .spaces(start))
        let listing: FunctionCallExprSyntax
        if sorted != nil {
            guard let access = proposed.calledExpression.as(MemberAccessExprSyntax.self),
                  let original = access.base?.as(FunctionCallExprSyntax.self) else { return false }
            listing = original
        } else {
            listing = proposed
        }
        guard let method = listing.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              let fields = listing.arguments.dropFirst().first?.expression.as(ArrayExprSyntax.self)
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: replacement.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let args = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: args) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            guard revised[proposed] == "Swift.Array<Foundation.URL>",
                  revised[fields] == "Swift.Array<Foundation.URLResourceKey>",
                  symbols.isFoundation(method, owner: .manager, matching: {
                      $0 == "contentsOfDirectory(at:includingPropertiesForKeys:options:)"
                  }), DirectoryResourceChild.resolvesKeys(fields, file: symbols) else { return false }
            guard sorted != nil else { return true }
            return matchesSort(proposed, file: symbols)
        }
    }

    private func matchesSort(_ proposed: FunctionCallExprSyntax, file: FoundationFileSymbols) -> Bool {
        let path = file.path
        let args = file.arguments
        guard let sort = proposed.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName,
              sort.refersToStandardLibrarySymbol(named: "sorted(by:)", in: path, compilerArguments: args),
              let closure = proposed.trailingClosure else { return false }
        let tokens = closure.tokens(viewMode: .sourceAccurate)
        let fields = tokens.filter { $0.text == "lastPathComponent" }
        guard fields.count == 2, fields.allSatisfy({ field in
            file.isFoundation(field, owner: .url) { $0 == "lastPathComponent" }
        }), let comparison = tokens.first(where: { $0.text == "<" }) else { return false }
        return comparison.refersToStandardLibrarySymbol(named: "<(_:_:)", in: path, compilerArguments: args)
    }
}

private final class ListingVisitor: SyntaxVisitor {
    var candidates = [DirectoryResourceList]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if let candidate = DirectoryResourceList(node) {
            candidates.append(candidate)
        }
    }
}
