import Foundation
import SwiftLintCore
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
            guard types[candidate.expression] == "Swift.String", candidate.resolvesOriginal(using: symbols),
                  let url = candidate.representativeFileURL(using: symbols, constants: finder.constants),
                  candidate.preservesSuffix(on: url),
                  candidate.resolvesProperty("pathExtension", bytes: bytes, path: path, args: compilerArguments)
            else { return nil }
            let position = candidate.expression.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private extension FileURLStringExtraction {
    func preservesSuffix(on url: URL) -> Bool {
        let text = property.text == "path" ? url.path : url.lastPathComponent
        let actual: String
        switch operation {
        case .cocoaProperty:
            // Compare the original Cocoa path operation with the proposed URL operation.
            // swiftlint:disable:next legacy_objc_type
            actual = (text as NSString).pathExtension
        case .components:
            guard url.lastPathComponent.utf8.contains(46) else { return false }
            actual = text.components(separatedBy: ".").last ?? ""
        case .split:
            guard url.lastPathComponent.utf8.contains(46) else { return false }
            actual = text.split(separator: ".").last.map(String.init) ?? ""
        }
        return actual.utf8.elementsEqual(url.pathExtension.utf8)
    }
}

private final class SuffixVisitor: SyntaxVisitor {
    var candidates = [FileURLStringExtraction]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) {
        constants.record(node)
    }

    override func visitPost(_ node: MemberAccessExprSyntax) {
        record(FileURLStringExtraction.cocoaProperty(node, named: "pathExtension"))
    }

    override func visitPost(_ node: InfixOperatorExprSyntax) {
        record(FileURLStringExtraction.lastSplitField(node, separator: "."))
    }

    private func record(_ candidate: FileURLStringExtraction?) {
        guard let candidate, ["path", "lastPathComponent"].contains(candidate.property.text) else { return }
        candidates.append(candidate)
    }
}
