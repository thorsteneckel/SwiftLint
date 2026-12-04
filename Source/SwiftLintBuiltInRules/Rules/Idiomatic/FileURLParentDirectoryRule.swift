import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FileURLParentDirectoryRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_parent_directory",
        name: "File URL Parent Directory",
        description: "Use the file URL's deletingLastPathComponent() when the parent path is equivalent",
        rationale: """
            Foundation URLs can find their parent directory directly. Cocoa string path operations can normalize
            repeated slashes differently, and rebuilding a relative file URL can lose its base. This analyzer
            checks known absolute file paths, both directory hints, and the URL representation when the original
            expression explicitly rebuilds a directory URL.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }",
            "import Foundation\nfunc parent(_ url: URL) -> URL { url.deletingLastPathComponent() }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let file = URL(fileURLWithPath: "/tmp/example.txt")
            let parent = ↓(file.path as NSString).deletingLastPathComponent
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
        let finder = ParentVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard types[candidate.expression] == "Swift.String", candidate.resolvesOriginal(using: symbols),
                  let sources = candidate.absoluteFileURLs(using: symbols, constants: finder.constants),
                  sources.allSatisfy({ candidate.preservesParent($0, asURL: false) }) else { return nil }
            let rebuilt = candidate.directoryInitializer(using: symbols).flatMap { call in
                sources.allSatisfy { candidate.preservesParent($0, asURL: true) } ? call : nil
            }
            let expression = rebuilt.map(ExprSyntax.init) ?? candidate.expression
            guard let original = types[expression],
                  candidate.resolvesParent(of: expression, asURL: rebuilt != nil, type: original,
                                           bytes: bytes, file: symbols) else { return nil }
            let reason = rebuilt == nil ? "Use deletingLastPathComponent().path on the file URL" :
                "Use deletingLastPathComponent() on the file URL"
            let position = expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position), reason: reason)
        }
    }
}

private extension FileURLStringExtraction {
    func absoluteFileURLs(using file: FoundationFileSymbols, constants: FileLocalConstants) -> [URL]? {
        guard file.isLocalURL(url, constants: constants) else { return nil }
        var bindings = Set<Int>()
        guard let source = constants.value(of: url, in: file.path, arguments: file.arguments, visited: &bindings),
              let first = source.as(FunctionCallExprSyntax.self)?.arguments.first, let label = first.label?.text,
              ["filePath", "fileURLWithPath"].contains(label) else { return nil }
        var names = Set<Int>()
        let value = constants.value(of: first.expression, in: file.path, arguments: file.arguments, visited: &names)
        guard let literal = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              literal.utf8.first == 47 else { return nil }
        // Avoid filesystem lookups while considering either outcome of a directory hint.
        if label == "filePath" {
            return [URL.DirectoryHint.isDirectory, .notDirectory].map { URL(filePath: literal, directoryHint: $0) }
        }
        return [URL(fileURLWithPath: literal, isDirectory: true), URL(fileURLWithPath: literal, isDirectory: false)]
    }

    func preservesParent(_ url: URL, asURL: Bool) -> Bool {
        // Compare the exact Cocoa string operation in the source.
        // swiftlint:disable:next legacy_objc_type
        let text = (url.path as NSString).deletingLastPathComponent
        let parent = url.deletingLastPathComponent()
        guard text.utf8.elementsEqual(parent.path.utf8) else { return false }
        guard asURL else { return true }
        let rebuilt = URL(fileURLWithPath: text, isDirectory: true)
        return rebuilt == parent && rebuilt.baseURL == parent.baseURL &&
            rebuilt.hasDirectoryPath == parent.hasDirectoryPath &&
            rebuilt.relativeString.utf8.elementsEqual(parent.relativeString.utf8) &&
            rebuilt.absoluteString.utf8.elementsEqual(parent.absoluteString.utf8)
    }

    func directoryInitializer(using file: FoundationFileSymbols) -> FunctionCallExprSyntax? {
        guard let arg = expression.parent?.as(LabeledExprSyntax.self), arg.label?.text == "fileURLWithPath",
              let call = arg.parent?.parent?.as(FunctionCallExprSyntax.self), !call.hasError,
              call.arguments.count == 2, call.arguments.first == arg, let hint = call.arguments.last,
              hint.label?.text == "isDirectory",
              hint.expression.as(BooleanLiteralExprSyntax.self)?.literal.text == "true"
        else { return nil }
        let callee = call.calledExpression
        guard ["URL", "Foundation.URL", "URL.init", "Foundation.URL.init"].contains(callee.trimmedDescription),
              let constructor = callee.lastToken(viewMode: .sourceAccurate),
              let type = constructor.text == "init"
                  ? callee.as(MemberAccessExprSyntax.self)?.base?.lastToken(viewMode: .sourceAccurate) : constructor,
              ResolvedSymbolPath(at: type, in: file.path, compilerArguments: file.arguments, requiringSystem: true)?
                  .components == ["Foundation", "URL"],
              file.isFoundation(constructor, owner: .url, matching: { $0 == "init(fileURLWithPath:isDirectory:)" })
        else { return nil }
        return call
    }

    func resolvesParent(
        of expression: ExprSyntax,
        asURL: Bool,
        type: String,
        bytes: [UInt8],
        file: FoundationFileSymbols
    ) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let text = "(" + url.trimmedDescription + ").deletingLastPathComponent()" + (asURL ? "" : ".path")
        guard end <= bytes.count,
              let parsed = Parser.parse(source: text).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let proposed = parsed.detached.with(\.leadingTrivia, .spaces(start))
        let member = proposed.as(MemberAccessExprSyntax.self)
        guard let call = (member?.base ?? proposed).as(FunctionCallExprSyntax.self),
              let method = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
        else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let args = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: args) { path, args in
            let revised = SourceKitExpressionTypes(file: path, compilerArguments: args)
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            guard revised[proposed] == type,
                  symbols.isFoundation(method, owner: .url, matching: { $0 == "deletingLastPathComponent()" })
            else { return false }
            return member.map { symbols.isFoundation($0.declName.baseName, owner: .url) { $0 == "path" } } != false
        }
    }
}

private final class ParentVisitor: SyntaxVisitor {
    var candidates = [FileURLStringExtraction]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: MemberAccessExprSyntax) {
        if let candidate = FileURLStringExtraction.cocoaProperty(node, named: "deletingLastPathComponent"),
           candidate.property.text == "path" { candidates.append(candidate) }
    }
}
