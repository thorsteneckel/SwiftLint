import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct StaticStringSplitRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "static_string_split",
        name: "Static String Split",
        description: "Use an array literal when splitting a string literal produces fixed strings",
        rationale: """
            Foundation's components(separatedBy:) keeps empty fields. Swift's split may discard them or stop at a
            specified limit. The analyzer evaluates the selected API with the literal options and checks the proposed
            array's type in its original context. It preserves unconverted substrings because their base string
            and indices are observable.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "let slices = \"one two\".split(separator: \" \")",
            "func words(_ text: String) -> [String] { text.split(separator: \" \").map(String.init) }",
        ]),
        triggeringExamples: #examples([
            "import Foundation\nlet fields = \"a,,b,\".↓components(separatedBy: \",\")",
            "let words = \"one two\".↓split(separator: \" \").map(String.init)",
        ]),
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile, compilerArguments: [String]) -> [StyleViolation] {
        guard let path = file.path else { return [] }
        guard !compilerArguments.isEmpty else {
            Issue.missingCompilerArguments(path: path, ruleID: Self.identifier).print()
            return []
        }
        let finder = SplitVisitor(viewMode: .sourceAccurate)
        finder.walk(file.syntaxTree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard let literal = candidate.arrayLiteral(types: types, path: path, args: compilerArguments),
                  candidate.preservesType(of: literal, bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            let position = candidate.member.declName.baseName.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position),
                                  reason: "Replace this static split with \(literal)")
        }
    }
}

private struct StaticSplit {
    let completeCall: FunctionCallExprSyntax
    let splitCall: FunctionCallExprSyntax
    let member: MemberAccessExprSyntax
    let receiver: StringLiteralExprSyntax
    let conversion: (map: TokenSyntax, type: TokenSyntax, initializer: TokenSyntax)?

    func arrayLiteral(types: SourceKitExpressionTypes, path: URL, args: [String]) -> String? {
        guard types[receiver] == "Swift.String", types[completeCall] == "Swift.Array<Swift.String>",
              let text = receiver.representedLiteralValue else { return nil }
        let parts: [String]
        if let conversion {
            guard types[splitCall] == "Swift.Array<Swift.Substring>",
                  conversion.map.refersToStandardLibrarySymbol(named: "map(_:)", in: path, compilerArguments: args),
                  conversion.type.refersToStandardLibrarySymbol(named: "String", in: path, compilerArguments: args),
                  conversion.initializer.refersToStandardLibrarySymbol(named: "init(_:)", in: path,
                                                                       compilerArguments: args),
                  let options = SplitOptions(arguments: splitCall.arguments),
                  let strings = options.split(text, method: member.declName.baseName, types: types,
                                              path: path, args: args) else { return nil }
            parts = strings
        } else {
            guard let arg = splitCall.arguments.onlyElement, arg.label?.text == "separatedBy",
                  let separator = arg.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
                  types[arg.expression] == "Swift.String", !separator.isEmpty,
                  member.declName.baseName.refersToSystemSymbol(
                      named: "components(separatedBy:)", inModules: ["Foundation", "FoundationEssentials"],
                      in: path, compilerArguments: args
                  ) else { return nil }
            parts = text.components(separatedBy: separator)
        }
        return "[" + parts.map { String(reflecting: $0) }.joined(separator: ", ") + "]"
    }

    func preservesType(of literal: String, bytes: [UInt8], path: URL, args: [String]) -> Bool {
        let start = completeCall.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = completeCall.endPositionBeforeTrailingTrivia.utf8Offset
        guard end <= bytes.count,
              let array = Parser.parse(source: literal).statements.onlyElement?.item.as(ArrayExprSyntax.self),
              !array.hasError else { return false }
        let atCallSite = array.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(start..<end, with: literal.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, arguments in
            let types = SourceKitExpressionTypes(file: file, compilerArguments: arguments)
            return types[atCallSite] == "Swift.Array<Swift.String>"
        }
    }
}

private final class SplitVisitor: SyntaxVisitor {
    var candidates = [StaticSplit]()

    override func visitPost(_ node: FunctionCallExprSyntax) {
        guard !node.hasError, node.trailingClosure == nil,
              let member = node.calledExpression.as(MemberAccessExprSyntax.self) else { return }
        if member.declName.baseName.text == "components", let text = member.base?.as(StringLiteralExprSyntax.self) {
            candidates.append(StaticSplit(completeCall: node, splitCall: node, member: member,
                                          receiver: text, conversion: nil))
            return
        }
        guard member.declName.baseName.text == "map", let transform = node.arguments.onlyElement,
              transform.label == nil, let initializer = transform.expression.as(MemberAccessExprSyntax.self),
              initializer.declName.baseName.text == "init", let type = stringType(initializer.base),
              let call = member.base?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let split = call.calledExpression.as(MemberAccessExprSyntax.self),
              split.declName.baseName.text == "split", let text = split.base?.as(StringLiteralExprSyntax.self)
        else { return }
        candidates.append(StaticSplit(completeCall: node, splitCall: call, member: split, receiver: text,
                                      conversion: (member.declName.baseName, type, initializer.declName.baseName)))
    }

    private func stringType(_ expression: ExprSyntax?) -> TokenSyntax? {
        if let member = expression?.as(MemberAccessExprSyntax.self),
           member.base?.as(DeclReferenceExprSyntax.self)?.baseName.text == "Swift" {
            return member.declName.baseName
        }
        return expression?.as(DeclReferenceExprSyntax.self)?.baseName
    }
}

private struct SplitOptions {
    private let separator: ExprSyntax
    private var limit = Int.max
    private var omitEmpty = true

    init?(arguments: LabeledExprListSyntax) {
        guard let separator = arguments.first(where: { ["separator", "whereSeparator"].contains($0.label?.text) })
        else { return nil }
        self.separator = separator.expression
        for argument in arguments where argument != separator {
            switch argument.label?.text {
            case "maxSplits":
                guard let token = argument.expression.as(IntegerLiteralExprSyntax.self)?.literal.text,
                      let count = Int(token.replacingOccurrences(of: "_", with: "")), count >= 0 else { return nil }
                limit = count
            case "omittingEmptySubsequences":
                guard let value = argument.expression.as(BooleanLiteralExprSyntax.self)?.literal else { return nil }
                omitEmpty = value.tokenKind == .keyword(.true)
            default: return nil
            }
        }
    }

    func split(
        _ text: String, method: TokenSyntax, types: SourceKitExpressionTypes, path: URL, args: [String]
    ) -> [String]? {
        if let keyPath = separator.as(KeyPathExprSyntax.self), keyPath.root == nil,
           let item = keyPath.components.onlyElement?.component.as(KeyPathPropertyComponentSyntax.self),
           item.declName.baseName.refersToStandardLibrarySymbol(named: "isWhitespace", in: path,
                                                                compilerArguments: args),
           method.refersToStandardLibrarySymbol(named: "split(maxSplits:omittingEmptySubsequences:whereSeparator:)",
                                                in: path, compilerArguments: args) {
            return text.split(maxSplits: limit, omittingEmptySubsequences: omitEmpty,
                              whereSeparator: \.isWhitespace).map(String.init)
        }
        guard let value = separator.as(StringLiteralExprSyntax.self)?.representedLiteralValue, !value.isEmpty,
              method.refersToStandardLibrarySymbol(named: "split(separator:maxSplits:omittingEmptySubsequences:)",
                                                   in: path, compilerArguments: args) else { return nil }
        switch types[separator] {
        case "Swift.Character":
            guard let character = value.onlyElement else { return nil }
            return text.split(separator: character, maxSplits: limit, omittingEmptySubsequences: omitEmpty)
                .map(String.init)
        case "Swift.String":
            return text.split(separator: value, maxSplits: limit, omittingEmptySubsequences: omitEmpty).map(String.init)
        default: return nil
        }
    }
}
