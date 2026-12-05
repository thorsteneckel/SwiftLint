import SwiftLintCore

struct FileURLMetadataDatesRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_metadata_dates",
        name: "File URL Metadata Dates",
        description: "Use the file URL's explicitly requested attribute modification or creation date",
        rationale: """
            POSIX ctime records a status change, including a change to file permissions. A creation date records birth.
            Use the typed date corresponding to the existing Foundation key and preserve any missing value.
            Reads of precise POSIX timestamps and content modification dates have separate contracts.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func timestamp(_ url: URL) throws -> Date? {
                try url.resourceValues(forKeys: [.attributeModificationDateKey]).attributeModificationDate
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func timestamp() -> Date? {
                let url = URL(fileURLWithPath: "/tmp/example")
                var value: AnyObject?
                try? ↓(url as NSURL).getResourceValue(&value, forKey: .attributeModificationDateKey)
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
        let birth = FileAttributeDate(attribute: "creationDate", resource: "creationDate")
        let resources = FileURLResourceDate(names: ["creationDate", "attributeModificationDate"])
        let positions = birth.positions(in: file, compilerArguments: compilerArguments) +
            resources.positions(in: file, compilerArguments: compilerArguments)
        return positions.sorted().map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
