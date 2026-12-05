import SwiftLintCore
import SwiftSyntax

struct FileURLRegularSizeRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_regular_size",
        name: "File URL Regular Size",
        description: "Read a regular file's optional logical size using isRegularFileKey and fileSizeKey",
        rationale: """
            A directory's FileManager size can be present even when its URL has no fileSize. Read both URL resource
            keys when the original attribute query checks for a regular file. Preserve nil for unavailable metadata
            and nonregular items, and preserve a measured zero for an empty regular file. Allocated space and open
            file descriptors have separate size contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func bytes(_ url: URL) -> Int? {
                try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func bytes() -> Int? {
                let url = URL(fileURLWithPath: "/tmp/example")
                let attrs = try? ↓FileManager.default.attributesOfItem(atPath: url.path)
                guard attrs?[.type] as? FileAttributeType == .typeRegular else { return nil }
                return attrs?[.size] as? Int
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
        let finder = RegularSizeVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.resolves(file: symbols, constants: finder.constants, types: types),
                  candidate.verify(bytes: bytes, file: symbols) else { return nil }
            let position = candidate.call.positionAfterSkippingLeadingTrivia
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: position))
        }
    }
}

private final class RegularSizeVisitor: SyntaxVisitor {
    var candidates = [RegularFileAttributeSize]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: ReturnStmtSyntax) {
        if let candidate = RegularFileAttributeSize(node) {
            candidates.append(candidate)
        }
    }
}
