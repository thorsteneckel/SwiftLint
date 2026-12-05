import SwiftLintCore
import SwiftSyntax

struct SymbolicLinkDestinationRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "symbolic_link_destination",
        name: "Symbolic Link Destination",
        description: "Use FileManager to read an immediate symbolic-link destination as an optional String",
        rationale: """
            FileManager.destinationOfSymbolicLink(atPath:) returns the link contents, including a relative or
            dangling destination. A readlink wrapper using Foundation's filesystem-string conversion and nil for a
            failed read can use try? with this API. Preserve raw bytes, errno, limited buffers, and deliberately
            different decoding or path resolution when they are part of the interface. A C input string containing
            an embedded NUL can identify a different file.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func target(_ path: String) -> String? {
                try? FileManager.default.destinationOfSymbolicLink(atPath: path)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Darwin
            import Foundation
            func target(_ path: String) -> String? {
                guard !path.utf8.contains(0) else { return nil }
                var bytes = [CChar](repeating: 0, count: Int(PATH_MAX))
                let used = Darwin.↓readlink(path, &bytes, bytes.count)
                guard used >= 0 else { return nil }
                return FileManager.default.string(withFileSystemRepresentation: bytes, length: used)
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
        let finder = LinkReaderVisitor(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.readers.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        let bytes = Array(file.contents.utf8)
        return finder.readers.compactMap { reader in
            guard reader.resolves(in: path, arguments: compilerArguments, types: types),
                  reader.verify(bytes: bytes, file: path, arguments: compilerArguments) else { return nil }
            let location = Location(file: file, position: reader.read.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location)
        }
    }
}

private final class LinkReaderVisitor: SyntaxVisitor {
    var readers = [SymbolicLinkReader]()

    override func visitPost(_ node: FunctionDeclSyntax) {
        if let reader = SymbolicLinkReader(node) {
            readers.append(reader)
        }
    }
}
