import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FilePathIsAbsoluteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_path_is_absolute",
        name: "File Path Is Absolute",
        description: "Use FilePath.isAbsolute to ask whether a file path is absolute",
        rationale: """
            On Apple platforms, a leading slash anchors a filesystem path. A Swift Character test can miss
            that slash when a combining mark follows it. FilePath.isAbsolute handles the path's native
            representation directly. Prefixes of URL strings, text identifiers and specific directories
            express different checks.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "func rooted(_ route: String) -> Bool { route.hasPrefix(\"/\") }",
            "import Foundation\nfunc test(_ url: URL) -> Bool { url.path.hasPrefix(\"/\") }",
        ]),
        triggeringExamples: #examples([
            """
            import System
            func rooted(_ path: FilePath) -> Bool { ↓path.string.hasPrefix("/") }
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
        let finder = RootVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            // SourceKit can elide the constructor range of a FilePath initialized from a literal.
            if let receiver = types[candidate.path], receiver != "System.FilePath" {
                return nil
            }
            guard types[candidate.expression] == "Swift.Bool",
                  candidate.symbols.allSatisfy({ token, names in
                      ResolvedSymbolPath(at: token, in: path, compilerArguments: compilerArguments,
                                         requiringSystem: true)?.components == names
                  }), candidate.resolvesProperty(bytes: bytes, file: path, arguments: compilerArguments)
            else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private struct RootTest {
    typealias Symbol = (TokenSyntax, [String])

    let expression: ExprSyntax
    let path: ExprSyntax
    let symbols: [Symbol]

    func resolvesProperty(bytes: [UInt8], file: URL, arguments: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let text = "(" + path.trimmedDescription + ").isAbsolute"
        guard end <= bytes.count,
              let property = Parser.parse(source: text).statements.onlyElement?.item.as(MemberAccessExprSyntax.self)
        else { return false }
        let proposed = property.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: file, compilerArguments: arguments) { file, args in
            let revised = SourceKitExpressionTypes(file: file, compilerArguments: args)
            return revised[proposed] == "Swift.Bool" && ResolvedSymbolPath(
                at: proposed.declName.baseName, in: file, compilerArguments: args, requiringSystem: true
            )?.components == ["System", "FilePath", "isAbsolute"]
        }
    }
}

private final class RootVisitor: SyntaxVisitor {
    var candidates = [RootTest]()

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil, let argument = node.arguments.onlyElement,
              let member = node.calledExpression.as(MemberAccessExprSyntax.self), let base = member.base else { return }
        let method = member.declName.baseName
        guard (method.text == "hasPrefix" && argument.label == nil) ||
              (method.text == "starts" && argument.label?.text == "with") else { return }
        if let source = pathString(base) {
            var required = source.symbols
            if source.utf8 {
                guard method.text == "starts", let bytes = argument.expression.as(MemberAccessExprSyntax.self),
                      bytes.declName.baseName.text == "utf8", isSlash(bytes.base) else { return }
                required.append((bytes.declName.baseName, ["Swift", "String", "utf8"]))
            } else {
                guard isSlash(argument.expression) else { return }
            }
            required.append((method, source.owner + [method.text == "starts" ? "starts(with:)" : "hasPrefix(_:)"]))
            candidates.append(RootTest(expression: ExprSyntax(node), path: source.path, symbols: required))
        } else if method.text == "starts", isSlash(argument.expression) {
            candidates.append(RootTest(expression: ExprSyntax(node), path: base,
                                       symbols: [(method, ["System", "FilePath", "starts(with:)"])]))
        }
    }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        guard !node.hasError, let token = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              token.text == "==" else { return }
        for (lhs, rhs) in [(node.leftOperand, node.rightOperand), (node.rightOperand, node.leftOperand)] {
            guard let first = lhs.as(MemberAccessExprSyntax.self), first.declName.baseName.text == "first",
                  let base = first.base, let source = pathString(base) else { continue }
            if source.utf8 {
                guard rhs.as(IntegerLiteralExprSyntax.self)?.literal.text == "47" else { continue }
            } else {
                guard isSlash(rhs) else { continue }
            }
            let symbols = source.symbols + [
                (first.declName.baseName, source.owner + ["first"]),
                (token, ["Swift", "Equatable", "==(_:_:)"]),
            ]
            candidates.append(RootTest(expression: ExprSyntax(node), path: source.path, symbols: symbols))
        }
    }

    private struct PathString {
        let path: ExprSyntax
        let utf8: Bool
        let symbols: [RootTest.Symbol]
        var owner: [String] { utf8 ? ["Swift", "String", "UTF8View"] : ["Swift", "String"] }
    }

    private func pathString(_ expression: ExprSyntax) -> PathString? {
        var value = expression
        var symbols = [RootTest.Symbol]()
        if let utf8 = value.as(MemberAccessExprSyntax.self), utf8.declName.baseName.text == "utf8",
           let base = utf8.base {
            symbols.append((utf8.declName.baseName, ["Swift", "String", "utf8"]))
            value = base
        }
        guard let member = value.as(MemberAccessExprSyntax.self), member.declName.baseName.text == "string",
              let path = member.base else { return nil }
        let utf8 = !symbols.isEmpty
        symbols.append((member.declName.baseName, ["System", "FilePath", "string"]))
        return PathString(path: path, utf8: utf8, symbols: symbols)
    }

    private func isSlash(_ expression: ExprSyntax?) -> Bool {
        expression?.as(StringLiteralExprSyntax.self)?.representedLiteralValue == "/"
    }
}
