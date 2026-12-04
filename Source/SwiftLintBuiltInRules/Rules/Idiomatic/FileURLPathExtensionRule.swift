import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FileURLPathExtensionRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_path_extension",
        name: "File URL Path Extension",
        description: "Use the file URL's pathExtension when it returns the same final suffix",
        rationale: """
            Foundation interprets leading dots, trailing dots and whitespace when finding an extension. A dot
            in a parent directory does not give the file an extension. The analyzer resolves the path operations
            and checks the actual suffix behavior on a known literal filename before suggesting the URL property.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\nlet result = URL(fileURLWithPath: \"archive.tar.gz\").pathExtension",
            """
            import Foundation
            let url = URL(fileURLWithPath: ".gitignore")
            let result = url.path.components(separatedBy: ".").last ?? ""
            """,
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let url = URL(fileURLWithPath: "archive.tar.gz")
            let result = ↓(url.path as NSString).pathExtension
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
        let finder = SuffixVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard types[candidate.expression] == "Swift.String",
                  candidate.matches(symbols: symbols, constants: finder.constants),
                  candidate.resolvesProperty(bytes: bytes, path: path, args: compilerArguments) else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private struct SuffixCandidate {
    enum Extraction { case pathExtension, components, split }
    typealias Symbol = (TokenSyntax, [String])

    let expression: ExprSyntax
    let url: ExprSyntax
    let property: TokenSyntax
    let extraction: Extraction
    let symbols: [Symbol]

    func matches(symbols fileSymbols: FoundationFileSymbols, constants: FileLocalConstants) -> Bool {
        guard fileSymbols.isFoundation(property, owner: .url, matching: { $0 == property.text }),
              fileSymbols.isLocalURL(url, constants: constants),
              let name = literalName(file: fileSymbols, constants: constants),
              symbols.allSatisfy({ token, names in
                  let selected = ResolvedSymbolPath(at: token, in: fileSymbols.path,
                                                    compilerArguments: fileSymbols.arguments)
                  return selected?.components == names
              }) else { return false }
        let representative = URL(fileURLWithPath: "/" + name, isDirectory: false)
        let text = property.text == "path" ? representative.path : representative.lastPathComponent
        let actual: String
        switch extraction {
        case .pathExtension:
            // Compare the original Cocoa path operation with the proposed URL operation.
            // swiftlint:disable:next legacy_objc_type
            actual = (text as NSString).pathExtension
        case .components:
            guard name.utf8.contains(46) else { return false }
            actual = text.components(separatedBy: ".").last ?? ""
        case .split:
            guard name.utf8.contains(46) else { return false }
            actual = text.split(separator: ".").last.map(String.init) ?? ""
        }
        return actual.utf8.elementsEqual(representative.pathExtension.utf8)
    }

    private func literalName(file: FoundationFileSymbols, constants: FileLocalConstants) -> String? {
        var visited = Set<Int>()
        guard let source = constants.value(of: url, in: file.path, arguments: file.arguments, visited: &visited),
              let argument = source.as(FunctionCallExprSyntax.self)?.arguments.first?.expression else { return nil }
        var pathBindings = Set<Int>()
        let value = constants.value(of: argument, in: file.path, arguments: file.arguments, visited: &pathBindings)
        guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let component = text.utf8.split(separator: 47).last,
              let name = String(bytes: component, encoding: .utf8) else { return nil }
        return name == "." || name == ".." ? nil : name
    }

    func resolvesProperty(bytes: [UInt8], path: URL, args: [String]) -> Bool {
        let start = expression.positionAfterSkippingLeadingTrivia.utf8Offset
        let end = expression.endPositionBeforeTrailingTrivia.utf8Offset
        let text = "(" + url.trimmedDescription + ").pathExtension"
        guard end <= bytes.count,
              let property = Parser.parse(source: text).statements.onlyElement?.item.as(MemberAccessExprSyntax.self)
        else { return false }
        let proposed = property.detached.with(\.leadingTrivia, .spaces(start))
        var preview = bytes
        preview.replaceSubrange(start..<end, with: text.utf8)
        guard let source = String(bytes: preview, encoding: .utf8) else { return false }
        return SourceKitEditorPreview.verify(source, replacing: path, compilerArguments: args) { file, arguments in
            let types = SourceKitExpressionTypes(file: file, compilerArguments: arguments)
            return types[proposed] == "Swift.String" && FoundationFileSymbols(path: file, arguments: arguments)
                .isFoundation(proposed.declName.baseName, owner: .url) { $0 == "pathExtension" }
        }
    }
}

private final class SuffixVisitor: SyntaxVisitor {
    var candidates = [SuffixCandidate]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: MemberAccessExprSyntax) {
        guard !node.hasError, node.declName.baseName.text == "pathExtension",
              let tuple = node.base?.as(TupleExprSyntax.self),
              let cast = tuple.elements.onlyElement?.expression.as(AsExprSyntax.self),
              cast.questionOrExclamationMark == nil,
              let type = cast.type.lastToken(viewMode: .sourceAccurate), type.text == "NSString",
              let path = stringPath(cast.expression), let url = path.base else { return }
        candidates.append(SuffixCandidate(expression: ExprSyntax(node), url: url, property: path.declName.baseName,
                                          extraction: .pathExtension, symbols: [
                                              (type, ["Foundation", "NSString"]),
                                              (node.declName.baseName, ["Foundation", "NSString", "pathExtension"]),
                                          ]))
    }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        guard !node.hasError, let coalesce = node.operator.as(BinaryOperatorExprSyntax.self)?.operator,
              coalesce.text == "??",
              let fallback = node.rightOperand.as(StringLiteralExprSyntax.self),
              fallback.representedLiteralValue?.isEmpty == true else { return }
        var required: [SuffixCandidate.Symbol] = [(coalesce, ["Swift", "??(_:_:)"])]
        var source = node.leftOperand
        let extraction: SuffixCandidate.Extraction
        if let map = source.as(FunctionCallExprSyntax.self) {
            guard map.trailingClosure == nil, let access = map.calledExpression.as(MemberAccessExprSyntax.self),
                  access.declName.baseName.text == "map",
                  let base = access.base,
                  let convert = map.arguments.onlyElement?.expression.as(MemberAccessExprSyntax.self),
                  convert.declName.baseName.text == "init",
                  let type = convert.base?.lastToken(viewMode: .sourceAccurate),
                  type.text == "String", convert.base?.trimmedDescription == "String" ||
                  convert.base?.trimmedDescription == "Swift.String" else { return }
            required.append((access.declName.baseName, ["Swift", "Optional", "map(_:)"]))
            required.append((type, ["Swift", "String"]))
            required.append((convert.declName.baseName, ["Swift", "String", "init(_:)"]))
            extraction = .split
            source = base
        } else {
            extraction = .components
        }
        guard let last = source.as(MemberAccessExprSyntax.self), last.declName.baseName.text == "last",
              let call = last.base?.as(FunctionCallExprSyntax.self), call.trailingClosure == nil,
              let arg = call.arguments.onlyElement,
              arg.expression.as(StringLiteralExprSyntax.self)?.representedLiteralValue == ".",
              let method = call.calledExpression.as(MemberAccessExprSyntax.self), let receiver = method.base,
              let path = stringPath(receiver), let url = path.base else { return }
        required.append((last.declName.baseName, ["Swift", "Array", "last"]))
        switch extraction {
        case .components:
            guard method.declName.baseName.text == "components", arg.label?.text == "separatedBy" else { return }
            required.append((method.declName.baseName, ["Foundation", "StringProtocol", "components(separatedBy:)"]))
        case .split:
            guard method.declName.baseName.text == "split", arg.label?.text == "separator" else { return }
            let split = "split(separator:maxSplits:omittingEmptySubsequences:)"
            required.append((method.declName.baseName, ["Swift", "String", split]))
        case .pathExtension: return
        }
        candidates.append(SuffixCandidate(expression: ExprSyntax(node), url: url, property: path.declName.baseName,
                                          extraction: extraction, symbols: required))
    }

    private func stringPath(_ value: ExprSyntax) -> MemberAccessExprSyntax? {
        guard let path = value.as(MemberAccessExprSyntax.self),
              ["path", "lastPathComponent"].contains(path.declName.baseName.text) else { return nil }
        return path
    }
}
