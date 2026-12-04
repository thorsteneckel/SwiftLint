import SwiftLintCore
import SwiftSyntax

struct FileResourceIDComparisonRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_resource_identifier_comparison",
        name: "File Resource Identifier Comparison",
        description: "Compare available Foundation file resource identifiers using isEqual(_:)",
        rationale: """
            Foundation returns opaque file resource identifiers. Two separate objects can describe the same file,
            including hard links. Identity operators compare the objects themselves. Optional equality also treats
            two missing identifiers as equal. Handle unavailable identifiers and compare existing identifiers with
            isEqual(_:). These identifiers are valid within a system session. Choose the link or its resolved target
            when obtaining the URLs.
            """,
        kind: .lint,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func sameFile(_ first: URL, _ second: URL) -> Bool? {
                guard let lhs = try? first.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
                      let rhs = try? second.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
                else { return nil }
                return lhs.isEqual(rhs)
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func sameFile(_ first: URLResourceValues, _ second: URLResourceValues) -> Bool {
                first.fileResourceIdentifier ↓=== second.fileResourceIdentifier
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
        guard AppleCompilerTarget.matches(compilerArguments), file.contents.contains("fileResourceIdentifier"),
              let tree = file.foldedSyntaxTree else { return [] }
        let finder = FileResourceIdentifierComparisons(viewMode: .sourceAccurate)
        finder.walk(tree)
        guard !finder.comparisons.isEmpty else { return [] }
        let types = SourceKitExpressionTypes(file: path, compilerArguments: compilerArguments)
        return finder.comparisons.compactMap { comparison in
            guard let reason = finder.reason(for: comparison, file: path, args: compilerArguments, types: types),
                  let token = comparison.operator.as(BinaryOperatorExprSyntax.self)?.operator else { return nil }
            let location = Location(file: file, position: token.positionAfterSkippingLeadingTrivia)
            return StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                                  location: location, reason: reason)
        }
    }
}
