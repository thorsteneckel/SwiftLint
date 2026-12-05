import Foundation
import SwiftLintCore
import SwiftParser
import SwiftSyntax

struct FileURLLastPathComponentRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_last_path_component",
        name: "File URL Last Path Component",
        description: "Use lastPathComponent when it yields the same filename for a known file URL",
        rationale: """
            A URL's final component can differ from the last field of its path. For example, the root URL's
            component is a slash, and percent-encoded slashes can be decoded differently by pathComponents.
            The analyzer checks the original operation and the filename returned by Foundation.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            "import Foundation\n_ = URL(fileURLWithPath: \"/\").path.components(separatedBy: \"/\").last ?? \"\"",
            "import Foundation\nlet last = \"identifier/a\".components(separatedBy: \"/\").last ?? \"\"",
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            let url = URL(fileURLWithPath: "/tmp/readme.txt")
            let name = ↓(url.path as NSString).lastPathComponent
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
        let finder = ComponentVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard types[candidate.expression] == "Swift.String", candidate.resolvesOriginal(using: symbols),
                  let url = candidate.representativeFileURL(using: symbols, constants: finder.constants) ??
                      candidate.literalFileURL(using: symbols, constants: finder.constants),
                  candidate.preservesFilename(on: url),
                  candidate.resolvesProperty("lastPathComponent", bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension FileURLStringExtraction {
    func literalFileURL(using file: FoundationFileSymbols, constants: FileLocalConstants) -> URL? {
        var visited = Set<Int>()
        guard let source = constants.value(of: url, in: file.path, arguments: file.arguments, visited: &visited),
              let force = source.as(ForceUnwrapExprSyntax.self),
              let call = force.expression.as(FunctionCallExprSyntax.self), let argument = call.arguments.onlyElement,
              argument.label?.text == "string", let token = call.calledExpression.lastToken(viewMode: .sourceAccurate),
              file.isFoundation(token, owner: .url, matching: { $0 == "init(string:)" }) else { return nil }
        var bindings = Set<Int>()
        let value = constants.value(of: argument.expression, in: file.path, arguments: file.arguments,
                                    visited: &bindings)
        guard let text = value?.as(StringLiteralExprSyntax.self)?.representedLiteralValue,
              let parsed = URL(string: text), parsed.isFileURL,
              parsed.host?.isEmpty != false || parsed.host?.lowercased() == "localhost" else { return nil }
        return parsed
    }

    func preservesFilename(on url: URL) -> Bool {
        let existing: String
        switch operation {
        case .cocoaProperty:
            // Compare with the exact Cocoa string operation present in the source.
            // swiftlint:disable:next legacy_objc_type
            existing = (url.path as NSString).lastPathComponent
        case .components:
            existing = property.text == "pathComponents"
                ? url.pathComponents.last ?? ""
                : url.path.components(separatedBy: "/").last ?? ""
        case .split: existing = url.path.split(separator: "/").last.map(String.init) ?? ""
        }
        return existing.utf8.elementsEqual(url.lastPathComponent.utf8)
    }
}

private final class ComponentVisitor: SyntaxVisitor {
    var candidates = [FileURLStringExtraction]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: MemberAccessExprSyntax) {
        if let candidate = FileURLStringExtraction.cocoaProperty(node, named: "lastPathComponent"),
           candidate.property.text == "path" {
            candidates.append(candidate)
        }
    }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        if let candidate = FileURLStringExtraction.lastSplitField(node, separator: "/"),
           candidate.property.text == "path" {
            candidates.append(candidate)
            return
        }
        guard let token = FileURLStringExtraction.emptyFallback(node),
              let last = node.leftOperand.as(MemberAccessExprSyntax.self), last.declName.baseName.text == "last",
              let path = last.base?.as(MemberAccessExprSyntax.self), path.declName.baseName.text == "pathComponents",
              let url = path.base else { return }
        let symbols: [FileURLStringExtraction.Symbol] = [
            (token, ["Swift", "??(_:_:)"]),
            (last.declName.baseName, ["Swift", "Array", "last"]),
        ]
        candidates.append(FileURLStringExtraction(expression: ExprSyntax(node), url: url,
                                                  property: path.declName.baseName, operation: .components,
                                                  symbols: symbols))
    }
}
