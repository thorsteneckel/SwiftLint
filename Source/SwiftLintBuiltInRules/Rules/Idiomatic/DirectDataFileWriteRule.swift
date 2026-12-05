import SwiftLintCore
import SwiftSyntax

struct DirectDataFileWriteRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "direct_data_file_write",
        name: "Direct Data File Write",
        description: "Write the complete Data value directly using the same file replacement and error policy",
        rationale: """
            Data.write(to:options:) can write an entire payload without copying or bridging it to NSData.
            Keep an ordinary write, atomic replacement and refusal to overwrite as distinct policies. An
            NSData write with an atomically argument returns a Boolean, so preserve the success result
            when using the throwing Data API. Replacing an item can change inode, links and metadata.
            A FileHandle may append, seek, or leave trailing bytes, and arbitrary NSData subclasses may
            implement their own write behavior.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func persist(_ bytes: Data, to url: URL) throws {
                try bytes.write(to: url, options: .atomic)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func persist(_ bytes: Data, to url: URL) throws {
                guard url.isFileURL else { return }
                try (bytes as NSData).↓write(to: url, options: .atomic)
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
        let finder = CompleteWriteVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.candidates.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let symbols = FoundationFileSymbols(path: path, arguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.candidates.compactMap { candidate in
            guard let reason = candidate.reason(symbols: symbols, constants: finder.constants, types: types,
                                                bytes: bytes) else { return nil }
            let name = candidate.member.declName.baseName
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: Location(file: file, position: name.positionAfterSkippingLeadingTrivia),
                                  reason: reason)
        }
    }
}

private final class CompleteWriteVisitor: SyntaxVisitor {
    var candidates = [DirectDataWrite]()
    var constants = FileLocalConstants()

    override func visitPost(_ node: VariableDeclSyntax) { constants.record(node) }

    override func visitPost(_ node: FunctionCallExprSyntax) {
        if let match = DirectDataWrite(node) {
            candidates.append(match)
        }
    }
}
