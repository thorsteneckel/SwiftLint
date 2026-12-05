import SwiftLintCore
import SwiftSyntax

struct SmallFileCompleteReadRule: AnalyzerRule {
    var configuration = SmallFileCompleteReadConfiguration()

    static let description = RuleDescription(
        identifier: "small_file_complete_read",
        name: "Small File Complete Read",
        description: "Read a small local regular file directly while preserving its result contract",
        rationale: """
            Data(contentsOf:) can replace opening a read-only FileHandle just to read all its bytes.
            readToEnd() returns nil at EOF, while a direct read of an empty file returns empty Data.
            Preserve the caller's treatment of empty inputs and failed reads. The analyzer checks a local file
            URL, its regular-file resource value and an upper bound on its reported size. Set maximum_file_size
            in bytes (65,536 by default). A metadata check is not a hard allocation bound if a file changes.
            Keep streaming reads for unknown or large inputs, and preserve explicit error and close handling.
            Main-actor reads are excluded.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func read(_ url: URL) throws -> Data? {
                try FileHandle(forReadingFrom: url).readToEnd()
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func read(_ url: URL) throws -> Data? {
                guard url.isFileURL else { return nil }
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard info.isRegularFile == true, let size = info.fileSize, size <= 65_536 else { return nil }
                return try? FileHandle(forReadingFrom: url).↓readToEnd()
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
        let finder = WholeFileVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard let reason = candidate.reason(symbols: symbols, types: types,
                                                maximum: configuration.maximumFileSize, bytes: bytes)
            else { return nil }
            let name = candidate.read.declName.baseName
            let location = Location(file: file, position: name.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}

private final class WholeFileVisitor: SyntaxVisitor {
    var candidates = [SmallFileRead]()

    override func visitPost(_ node: FunctionDeclSyntax) {
        if let site = SmallFileRead(node) {
            candidates.append(site)
        }
    }
}
