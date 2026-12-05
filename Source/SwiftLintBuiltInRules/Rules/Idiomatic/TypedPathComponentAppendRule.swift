import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct TypedPathComponentAppendRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "typed_path_component_append",
        name: "Typed Path Component Append",
        description: "Append a known single component to the source file URL or FilePath",
        rationale: """
            Foundation file URLs and System FilePath can append a component without joining path text.
            This analyzer checks absolute file paths built from known strings. It verifies the original and
            replacement APIs, preserves the consumer's result type, and compares URL encoding and directory
            hints. Relative roots, absolute children, dot components and foreign path syntax are skipped.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func join(_ path: String, _ name: String) -> String { path + \"/\" + name }",
            "import Foundation\nfunc add(_ base: URL) -> URL { base.appendingPathComponent(\"log\") }",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let root = URL(fileURLWithPath: "/tmp/example", isDirectory: true)
            let child = ↓URL(fileURLWithPath: root.path + "/log", isDirectory: false)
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
        let finder = PathComponentJoinVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { join in
            guard join.resolves(using: symbols, types: types),
                  let child = join.child(in: symbols, constants: finder.constants),
                  let consumer = JoinConsumer(join, file: symbols),
                  let type = types[consumer.expression], consumer.preserves(join, child: child.value, types: types,
                                                                            file: symbols, constants: finder.constants)
            else { return nil }
            let proposal = consumer.proposal(for: join, child: child.source)
            guard consumer.resolves(proposal, type: type, join: join, bytes: bytes, file: symbols) else { return nil }
            let location = Location(file: file, position: consumer.expression.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: "Append the path component with `\(proposal)`")
        }
    }
}

private struct JoinConsumer {
    enum Output {
        case text, filePath, legacyURL(String?), modernURL(String?)
    }

    let expression: ExprSyntax
    let output: Output

    init?(_ join: PathComponentJoin, file: FoundationFileSymbols) {
        guard let first = join.expression.parent?.as(LabeledExprSyntax.self),
              let call = first.parent?.parent?.as(FunctionCallExprSyntax.self), call.arguments.first == first else {
            expression = join.expression
            output = .text
            return
        }
        if !join.isURL, let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
           ["FilePath", "init"].contains(name.text), first.label == nil,
           call.arguments.count == 1, call.isSystemPathInitializer(file, literal: false) {
            expression = ExprSyntax(call)
            output = .filePath
            return
        }
        guard let label = first.label?.text, ["fileURLWithPath", "filePath"].contains(label) else {
            expression = join.expression
            output = .text
            return
        }
        guard join.isURL, let url = Self.urlOutput(call, label: label, file: file) else { return nil }
        expression = ExprSyntax(call)
        output = url
    }

    private static func urlOutput(
        _ call: FunctionCallExprSyntax, label: String, file: FoundationFileSymbols
    ) -> Output? {
        let callee = call.calledExpression
        guard !call.hasError, call.trailingClosure == nil,
              ["URL", "Foundation.URL", "URL.init", "Foundation.URL.init"].contains(callee.trimmedDescription),
              let name = callee.lastToken(viewMode: .sourceAccurate),
              let owner = name.text == "init"
                  ? callee.as(MemberAccessExprSyntax.self)?.base?.lastToken(viewMode: .sourceAccurate) : name,
              ResolvedSymbolPath(at: owner, in: file.path, compilerArguments: file.arguments, requiringSystem: true)?
                  .components == ["Foundation", "URL"], call.arguments.count <= 2 else { return nil }
        let hint = call.arguments.dropFirst().first
        if label == "fileURLWithPath" {
            let selector = hint == nil ? "init(fileURLWithPath:)" : "init(fileURLWithPath:isDirectory:)"
            guard file.isFoundation(name, owner: .url, matching: { $0 == selector }) else { return nil }
            guard let hint else { return .legacyURL(nil) }
            guard hint.label?.text == "isDirectory",
                  let value = hint.expression.as(BooleanLiteralExprSyntax.self) else { return nil }
            return .legacyURL(value.literal.text)
        }
        guard file.isFoundation(name, owner: .url, matching: { $0 == "init(filePath:directoryHint:relativeTo:)" })
        else { return nil }
        guard let hint else { return .modernURL(nil) }
        guard hint.label?.text == "directoryHint", let member = hint.expression.as(MemberAccessExprSyntax.self),
              member.base == nil else { return nil }
        let directory = member.declName.baseName
        guard ["isDirectory", "notDirectory", "inferFromPath"].contains(directory.text),
              file.isFoundation(directory, owner: .url, matching: { $0 == directory.text }) else { return nil }
        return .modernURL(directory.text)
    }

    func preserves(
        _ join: PathComponentJoin,
        child: String,
        types: SourceKitExpressionTypes,
        file: FoundationFileSymbols,
        constants: FileLocalConstants
    ) -> Bool {
        if !join.isURL {
            guard let root = join.absoluteSystemPath(using: file, constants: constants, types: types)
            else { return false }
            let text = (root == "/" ? root : root + "/") + child
            let raw = join.sourcePath(root, child: child)
            if raw.utf8.elementsEqual(text.utf8) {
                return true
            }
            if case .filePath = output, root == "/" {
                return raw.utf8.elementsEqual(("/" + text).utf8)
            }
            return false
        }
        guard let roots = file.absoluteFileURLs(for: join.base, constants: constants) else { return false }
        return roots.allSatisfy { preservesURL($0, child: child, original: join.sourcePath($0.path, child: child)) }
    }

    private func preservesURL(_ root: URL, child: String, original: String) -> Bool {
        switch output {
        case .text:
            return root.appendingPathComponent(child, isDirectory: false).path.utf8.elementsEqual(original.utf8)
        case let .legacyURL(directory):
            // With implicit hints both APIs may consult the filesystem. Check either possible result without I/O.
            return (directory.map { [$0 == "true"] } ?? [false, true]).allSatisfy {
                sameURL(URL(fileURLWithPath: original, isDirectory: $0),
                        root.appendingPathComponent(child, isDirectory: $0))
            }
        case let .modernURL(hint):
            let directory: URL.DirectoryHint = switch hint {
            case "isDirectory": .isDirectory
            case "notDirectory": .notDirectory
            default: .inferFromPath
            }
            return sameURL(URL(filePath: original, directoryHint: directory),
                           root.appending(component: child, directoryHint: directory))
        case .filePath: return false
        }
    }

    private func sameURL(_ left: URL, _ right: URL) -> Bool {
        left == right && left.baseURL == right.baseURL && left.hasDirectoryPath == right.hasDirectoryPath &&
            left.absoluteString.utf8.elementsEqual(right.absoluteString.utf8) &&
            left.relativeString.utf8.elementsEqual(right.relativeString.utf8)
    }

    func proposal(for join: PathComponentJoin, child: String) -> String {
        let base = join.base.is(DeclReferenceExprSyntax.self) ? join.base.trimmedDescription :
            "(" + join.base.trimmedDescription + ")"
        switch output {
        case .filePath: return base + ".appending(\(child))"
        case .text:
            return join.isURL ? base + ".appendingPathComponent(\(child), isDirectory: false).path" :
                base + ".appending(\(child)).string"
        case let .legacyURL(hint):
            let argument = hint.map { ", isDirectory: \($0)" } ?? ""
            return base + ".appendingPathComponent(\(child)\(argument))"
        case let .modernURL(hint):
            let argument = hint.map { ", directoryHint: .\($0)" } ?? ""
            return base + ".appending(component: \(child)\(argument))"
        }
    }

    func resolves(
        _ proposal: String,
        type: String,
        join: PathComponentJoin,
        bytes: [UInt8],
        file: FoundationFileSymbols
    ) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= bytes.count,
              let parsed = Parser.parse(source: proposal).statements.onlyElement?.item.as(ExprSyntax.self)
        else { return false }
        let proposed = parsed.detached.with(\.leadingTrivia, .spaces(start))
        let field = proposed.as(MemberAccessExprSyntax.self)
        guard let call = (field?.base ?? proposed).as(FunctionCallExprSyntax.self),
              let name = call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: proposal.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        let args = file.arguments
        return SourceKitEditorPreview.verify(source, replacing: file.path, compilerArguments: args) { path, args in
            guard SourceKitExpressionTypes(file: path, compilerArguments: args)[proposed] == type else { return false }
            let symbols = FoundationFileSymbols(path: path, arguments: args)
            if join.isURL {
                let selector: String
                switch output {
                case .modernURL: selector = "appending(component:directoryHint:)"
                case .legacyURL(nil): selector = "appendingPathComponent(_:)"
                default: selector = "appendingPathComponent(_:isDirectory:)"
                }
                return symbols.isFoundation(name, owner: .url) { $0 == selector } &&
                    field.map { symbols.isFoundation($0.declName.baseName, owner: .url) { $0 == "path" } } != false
            }
            let request = Request.cursorInfoWithoutSymbolGraph(
                file: path.filepath, offset: ByteCount(name.positionAfterSkippingLeadingTrivia), arguments: args
            )
            guard let selected = try? request.sendIfNotDisabled(), selected["key.is_system"]?.isEqualTo(true) == true,
                  selected["key.usr"] as? String == "s:6System8FilePathV9appendingyACSSnF" else { return false }
            return field.map {
                ResolvedSymbolPath(at: $0.declName.baseName, in: path, compilerArguments: args, requiringSystem: true)?
                    .components == ["System", "FilePath", "string"]
            } != false
        }
    }
}
