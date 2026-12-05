import SwiftLintCore
import SwiftSyntax

struct StreamedFileLineResultRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "streamed_file_line_result",
        name: "Streamed File Line Result",
        description: "Accumulate a scalar file-line result without storing every line in an array",
        rationale: """
            Foundation URL.lines already reads text asynchronously. When an array only supplies its count,
            emptiness, first or last line, the same iterator can accumulate the answer in bounded space.
            Consume it to the end to retain late read failures. Keep the existing decoder, line separators,
            deployment availability and error policy. Other text encodings and binary data need their own reader.
            """,
        kind: .performance,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func count(_ url: URL) async throws -> Int {
                try await url.lines.reduce(0) { count, _ in count + 1 }
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func count(_ url: URL) async throws -> Int {
                guard url.isFileURL else { return 0 }
                var lines: [String] = []
                for try await line in url.lines { lines.append(line) }
                return lines.↓count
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
        let finder = BufferedLineVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let buffers = BufferedFileLines.emptyArrayPositions(in: file, path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard candidate.matches(symbols: symbols, constants: finder.constants, types: types,
                                    buffers: buffers, bytes: bytes) else { return nil }
            let result = candidate.result.declName.baseName
            let reason = "Consume all file lines with \(candidate.aggregate.operation)"
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: result.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private final class BufferedLineVisitor: SyntaxVisitor {
    var candidates = [BufferedFileLines]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: CodeBlockSyntax) {
        if let match = BufferedFileLines(loopIn: node) {
            candidates.append(match)
        }
    }

    override func visitPost(_ node: MemberAccessExprSyntax) {
        if let match = BufferedFileLines(reductionResult: node) {
            candidates.append(match)
        }
    }
}
