import SwiftLintCore

struct FileURLContentAccessDateRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_content_access_date",
        name: "File URL Content Access Date",
        description: "Read a file URL's contentAccessDate using typed resource values",
        rationale: """
            Foundation already supplies this file date as an optional Date. Reading the same resource key
            through the Swift URL preserves available values, failures and the original timestamp precision.
            This check preserves the distinction between an unavailable date and an available date.
            A filesystem's update policy determines how current its access dates are.
            POSIX timestamp reads retain their own precision.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func timestamp(_ url: URL) throws -> Date? {
                try url.resourceValues(forKeys: [.contentAccessDateKey]).contentAccessDate
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func timestamp() -> Date? {
                let url = URL(fileURLWithPath: "/tmp/example")
                var value: AnyObject?
                try? ↓(url as NSURL).getResourceValue(&value, forKey: .contentAccessDateKey)
                return value as? Date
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
        let query = FileURLResourceDate(names: ["contentAccessDate"])
        return query.positions(in: file, compilerArguments: compilerArguments).map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
