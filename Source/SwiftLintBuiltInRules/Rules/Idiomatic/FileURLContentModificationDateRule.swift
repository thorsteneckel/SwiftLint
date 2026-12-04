import SwiftLintCore

struct FileURLContentModificationDateRule: AnalyzerRule {
    var configuration = SeverityConfiguration<Self>(.warning)

    static let description = RuleDescription(
        identifier: "file_url_content_modification_date",
        name: "File URL Content Modification Date",
        description: "Read a file URL's contentModificationDate when querying the date of the last content change",
        rationale: """
            Foundation's file modification attribute and the URL content modification resource describe the same date.
            The rule recognizes a single optional Date read from a fresh file URL. It preserves missing values,
            propagated errors, and separate reads of creation dates, attribute-change times or POSIX timestamps.
            A Foundation NSURL out parameter explicitly fetching contentModificationDateKey is also supported.
            """,
        kind: .idiomatic,
        nonTriggeringExamples: #examples([
            """
            import Foundation
            func updated(_ path: String) throws -> Date? {
                try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
            }
            """.asExample(testOnLinux: false, testOnWindows: false),
        ]),
        triggeringExamples: #examples([
            """
            import Foundation
            func updated() -> Date? {
                let url = URL(fileURLWithPath: "/tmp/example")
                return try? ↓FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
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
        let query = FileAttributeDate(attribute: "modificationDate", resource: "contentModificationDate")
        let bridge = FileURLResourceDate(names: ["contentModificationDate"])
        let positions = query.positions(in: file, compilerArguments: compilerArguments) +
            bridge.positions(in: file, compilerArguments: compilerArguments)
        return positions.sorted().map { position in
            StyleViolation(ruleDescription: Self.description, severity: configuration.severity,
                           location: Location(file: file, position: position))
        }
    }
}
