import Foundation
import SourceKittenFramework
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct LexicalDotPathComponentRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "lexical_dot_path_component",
        name: "Lexical Dot Path Component",
        description: "Omit a dot component before lexically normalizing an anchored FilePath",
        rationale: """
            FilePath.lexicallyNormalized() already removes current-directory components. A bare relative dot
            can designate a real working directory. Filesystem operations can also observe a trailing dot
            before normalization. The analyzer checks only lexical normalization of known absolute System paths.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet path = URL(fileURLWithPath: \".\")",
            "let path = \"/root/./file\"",
        ]),
        triggeringExamples: #examples([
            """
            import System
            let root = FilePath("/work")
            let path = root.↓appending(".").lexicallyNormalized()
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
        guard AppleCompilerTarget.matches(compilerArguments) else { return [] }
        let finder = DotVisitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard types[candidate.expression] == "System.FilePath",
                  candidate.normalize.refersToSystemPath("lexicallyNormalized()", path: path, args: compilerArguments),
                  let proposal = candidate.proposal(constants: finder.constants, types: types,
                                                    path: path, args: compilerArguments),
                  candidate.resolves(proposal, bytes: bytes, path: path, args: compilerArguments) else { return nil }
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: candidate.position))
        }
    }
}

private struct DotComponent {
    let expression: FunctionCallExprSyntax
    let normalize: TokenSyntax
    let call: FunctionCallExprSyntax
    let argument: StringLiteralExprSyntax
    let text: String
    let withoutDots: String
    let append: MemberAccessExprSyntax?
    var position: AbsolutePosition {
        append?.declName.positionAfterSkippingLeadingTrivia ?? argument.positionAfterSkippingLeadingTrivia
    }

    func proposal(
        constants: FileLocalConstants, types: SourceKitExpressionTypes, path: URL, args: [String]
    ) -> String? {
        let quoted = String(reflecting: withoutDots)
        if let append, let base = append.base {
            var visited = Set<Int>()
            guard append.declName.baseName.refersToStringAppend(path: path, args: args),
                  let origin = constants.value(of: base, in: path, arguments: args, visited: &visited),
                  let anchor = origin.as(FunctionCallExprSyntax.self),
                  let literal = anchor.arguments.onlyElement?.expression.as(StringLiteralExprSyntax.self),
                  let root = literal.representedLiteralValue, Self.isAnchored(root),
                  isFilePathLiteral(anchor, argument: literal, types: types, path: path, args: args) else { return nil }
            let prefix = "(" + base.trimmedDescription + ")"
            return withoutDots.isEmpty ? prefix : prefix + ".appending(" + quoted + ")"
        }
        guard Self.isAnchored(text), isFilePathLiteral(call, argument: argument, types: types, path: path, args: args)
        else { return nil }
        return call.calledExpression.trimmedDescription + "(" + quoted + ")"
    }

    private static func isAnchored(_ value: String) -> Bool {
        value.utf8.first == 47 && !value.utf8.contains(0) && !value.utf8.split(separator: 47).contains {
            $0.elementsEqual([46, 46])
        }
    }

    private func isFilePathLiteral(
        _ call: FunctionCallExprSyntax,
        argument: StringLiteralExprSyntax,
        types: SourceKitExpressionTypes,
        path: URL,
        args: [String]
    ) -> Bool {
        guard call.arguments.onlyElement?.label == nil, call.trailingClosure == nil,
              ["FilePath", "System.FilePath"].contains(call.calledExpression.trimmedDescription),
              let name = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              types[argument] == "System.FilePath"
        else { return false }
        return ResolvedSymbolPath(at: name, in: path, compilerArguments: args, requiringSystem: true)?
            .components == ["System", "FilePath"]
    }

    func resolves(_ base: String, bytes: [UInt8], path: URL, args: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let text = base + ".lexicallyNormalized()"
        guard end <= bytes.count,
              let parsed = Parser.parse(source: text).statements.onlyElement?.item.as(FunctionCallExprSyntax.self)
        else { return false }
        let proposed = parsed.detached.with(\.leadingTrivia, .spaces(start))
        guard let normalization = proposed.calledExpression.as(MemberAccessExprSyntax.self) else { return false }
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let contents = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(contents, replacing: path, compilerArguments: args) { file, arguments in
            let types = SourceKitExpressionTypes(file: file, compilerArguments: arguments)
            guard types[proposed] == "System.FilePath",
                  normalization.declName.baseName.refersToSystemPath(
                      "lexicallyNormalized()", path: file, args: arguments
                  )
            else { return false }
            if append != nil, withoutDots.isEmpty {
                return true
            }
            guard let call = normalization.base?.as(FunctionCallExprSyntax.self) else { return false }
            if append != nil {
                return call.calledExpression.as(MemberAccessExprSyntax.self)?.declName.baseName
                    .refersToStringAppend(path: file, args: arguments) == true
            }
            guard let literal = call.arguments.onlyElement?.expression.as(StringLiteralExprSyntax.self)
            else { return false }
            return isFilePathLiteral(call, argument: literal, types: types, path: file, args: arguments)
        }
    }
}

private final class DotVisitor: SyntaxVisitor {
    var candidates = [DotComponent]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.arguments.isEmpty, node.trailingClosure == nil,
              let normalize = node.calledExpression.as(MemberAccessExprSyntax.self),
              normalize.declName.baseName.text == "lexicallyNormalized",
              let call = normalize.base?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let arg = call.arguments.onlyElement, arg.label == nil,
              let literal = arg.expression.as(StringLiteralExprSyntax.self), let text = literal.representedLiteralValue,
              !text.utf8.contains(0) else { return }
        let parts = text.utf8.split(separator: 47, omittingEmptySubsequences: false)
        guard parts.contains(where: { $0.elementsEqual([46]) }), !parts.contains(where: { $0.elementsEqual([46, 46]) })
        else { return }
        let fields = parts.filter { !$0.isEmpty && !$0.elementsEqual([46]) }
        guard let clean = String(bytes: fields.joined(separator: [47]), encoding: .utf8) else { return }
        let append = call.calledExpression.as(MemberAccessExprSyntax.self).flatMap {
            $0.declName.baseName.text == "appending" ? $0 : nil
        }
        if append != nil, text.utf8.first == 47 {
            return
        }
        let withoutDots = (text.utf8.first == 47 ? "/" : "") + clean
        candidates.append(DotComponent(expression: node, normalize: normalize.declName.baseName, call: call,
                                       argument: literal, text: text, withoutDots: withoutDots, append: append))
    }
}

private extension TokenSyntax {
    func refersToSystemPath(_ operation: String, path: URL, args: [String]) -> Bool {
        ResolvedSymbolPath(at: self, in: path, compilerArguments: args, requiringSystem: true)?
            .components == ["System", "FilePath", operation]
    }

    func refersToStringAppend(path: URL, args: [String]) -> Bool {
        let request = Request.cursorInfoWithoutSymbolGraph(
            file: path.filepath, offset: ByteCount(positionAfterSkippingLeadingTrivia), arguments: args
        )
        guard let info = try? request.sendIfNotDisabled() else { return false }
        return info["key.is_system"]?.isEqualTo(true) == true &&
            info["key.usr"] as? String == "s:6System8FilePathV9appendingyACSSnF"
    }
}
