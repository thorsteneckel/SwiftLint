import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FileHandleReadingURLRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_handle_reading_url",
        name: "File Handle Reading URL",
        description: "Open a known local file URL using try? FileHandle(forReadingFrom:) to preserve nil on failure",
        rationale: """
            Foundation can open a local file URL directly. When replacing its path-based failable initializer,
            use try? to preserve optional failure handling. The analyzer follows immutable, directly initialized
            file URLs rooted in NUL-free literal paths or Foundation's default file-manager directories.
            Embedded NULs can give the path and URL APIs different behavior. Relative URLs can also inherit a
            remote scheme. Arbitrary URLs and dynamically constructed paths need additional context.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nfunc open(_ url: URL) -> FileHandle? { FileHandle(forReadingAtPath: url.path) }",
            "import Foundation\nlet handle = FileHandle(forReadingAtPath: \"/tmp/input\")",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet url = URL(fileURLWithPath: \"in\")\n_ = ↓FileHandle(forReadingAtPath: url.path)",
            "import Foundation\nlet handle = ↓FileHandle(forReadingAtPath: URL(fileURLWithPath: \"input\").path)",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = PathOpenings(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        let symbols = ReadingURLSymbols(path: path, arguments: compilerArguments)
        return finder.openings.compactMap { opening in
            guard symbols.isFoundation(opening.handle, owner: .handle, matching: { $0 == "init(forReadingAtPath:)" }),
                  symbols.isFoundation(opening.path, owner: .url, matching: { $0 == "path" }),
                  symbols.isLocalURL(opening.base, bindings: finder.bindings) else { return nil }
            return StyleViolation(
                ruleDescription: Self.description, severity: configuration.severity,
                location: Location(file: file, position: opening.position)
            )
        }
    }
}

private struct ReadingURLSymbols {
    let path: URL
    let arguments: [String]

    func isLocalURL(_ expression: ExprSyntax, bindings: [Int: ExprSyntax]) -> Bool {
        var current = expression
        var visited = Set<Int>()
        while let value = originalValue(current, bindings: bindings, visited: &visited) {
            guard let call = value.as(FunctionCallExprSyntax.self) else { return isFileManagerDirectory(value) }
            guard let first = call.arguments.first, isSafePath(first.expression, bindings: bindings),
                  let token = call.calledExpression.lastToken(viewMode: .sourceAccurate) else { return false }
            if let label = first.label?.text, ["fileURLWithPath", "filePath"].contains(label) {
                guard call.arguments.allSatisfy({ argument in
                    argument.label?.text != "relativeTo" || argument.expression.is(NilLiteralExprSyntax.self)
                }) else { return false }
                return isFoundation(token, owner: .url) { $0.hasPrefix("init(\(label):") }
            }
            guard let base = call.calledExpression.as(MemberAccessExprSyntax.self)?.base,
                  isFoundation(token, owner: .url, matching: {
                      $0.hasPrefix("appendingPathComponent(") || $0 == "appending(path:directoryHint:)"
                  }) else { return false }
            current = base
        }
        return false
    }

    private func originalValue(
        _ expression: ExprSyntax, bindings: [Int: ExprSyntax], visited: inout Set<Int>
    ) -> ExprSyntax? {
        var current = expression
        while let identifier = current.as(DeclReferenceExprSyntax.self)?.baseName {
            guard let reference = cursor(identifier), reference["key.filepath"] as? String == path.filepath,
                  let offset = reference["key.offset"] as? Int64,
                  visited.insert(Int(offset)).inserted, let value = bindings[Int(offset)] else { return nil }
            current = value
        }
        return current
    }

    private func isSafePath(_ expression: ExprSyntax, bindings: [Int: ExprSyntax]) -> Bool {
        var visited = Set<Int>()
        let value = originalValue(expression, bindings: bindings, visited: &visited)
        guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue else { return false }
        return !text.utf8.contains(0)
    }

    private func isFileManagerDirectory(_ expression: ExprSyntax) -> Bool {
        guard let member = expression.as(MemberAccessExprSyntax.self),
              let manager = member.base?.as(MemberAccessExprSyntax.self), manager.declName.baseName.text == "default",
              isFoundation(manager.declName.baseName, owner: .manager, matching: { $0 == "default" }) else {
            return false
        }
        return isFoundation(member.declName.baseName, owner: .manager) {
            ["temporaryDirectory", "homeDirectoryForCurrentUser"].contains($0)
        }
    }

    func isFoundation(_ token: TokenSyntax, owner: FoundationOwner, matching matches: (String) -> Bool) -> Bool {
        guard let response = cursor(token) else { return false }
        let secondary = response["key.secondary_symbols"] as? [[String: any SourceKitRepresentable]] ?? []
        return ([response] + secondary).contains { symbol in
            guard symbol["key.is_system"]?.isEqualTo(true) == true,
                  let name = symbol["key.name"] as? String, matches(name),
                  let module = symbol["key.modulename"] as? String, let usr = symbol["key.usr"] as? String,
                  module == "Foundation" || module.hasPrefix("Foundation.") || module == "FoundationEssentials"
            else { return false }
            return owner.recognizes(usr)
        }
    }

    private func cursor(_ token: TokenSyntax) -> [String: any SourceKitRepresentable]? {
        try? Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(token.positionAfterSkippingLeadingTrivia), arguments: arguments
        ).sendIfNotDisabled()
    }
}

private enum FoundationOwner {
    case handle, url, manager

    func recognizes(_ usr: String) -> Bool {
        switch self {
        case .handle: usr.hasPrefix("c:objc(cs)NSFileHandle(") || usr.hasPrefix("s:10Foundation10FileHandleC")
        case .url: usr.hasPrefix("s:10Foundation3URLV") || usr.hasPrefix("s:20FoundationEssentials3URLV")
        case .manager: usr.hasPrefix("c:objc(cs)NSFileManager(") || usr.hasPrefix("s:10Foundation11FileManagerC")
        }
    }
}

private struct PathOpening {
    let position: AbsolutePosition
    let handle: TokenSyntax
    let path: TokenSyntax
    let base: ExprSyntax
}

private final class PathOpenings: SyntaxVisitor {
    var openings = [PathOpening]()
    var bindings = [Int: ExprSyntax]()

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.bindingSpecifier.tokenKind == .keyword(.let), node.attributes.isEmpty {
            for binding in node.bindings {
                if let name = binding.pattern.as(IdentifierPatternSyntax.self)?.identifier,
                   let value = binding.initializer?.value {
                    bindings[name.positionAfterSkippingLeadingTrivia.utf8Offset] = value
                }
            }
        }
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let argument = node.arguments.onlyElement, argument.label?.text == "forReadingAtPath",
              let member = argument.expression.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "path",
              let base = member.base, let callee = node.calledExpression.lastToken(viewMode: .sourceAccurate),
              ["FileHandle", "init"].contains(callee.text) else { return .visitChildren }
        openings.append(PathOpening(
            position: node.positionAfterSkippingLeadingTrivia, handle: callee,
            path: member.declName.baseName, base: base
        ))
        return .visitChildren
    }
}
