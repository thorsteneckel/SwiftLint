import Foundation
import SwiftLintCore

struct SwiftScriptShebangRule: OptInRule, SourceKitFreeRule {
    var configuration = SwiftScriptShebangConfiguration()
    var shouldLintEmptyFiles: Bool { true }

    static let description = RuleDescription(
        identifier: "swift_script_shebang",
        name: "Swift Script Shebang",
        description: "Start Swift scripts in the configured directories with an approved interpreter",
        rationale: """
            Configure `script_directories` with the directories containing executable Swift source, for example
            `["Scripts"]`. Relative paths start at the working directory where SwiftLint runs. Directories include
            their descendants. The default empty list leaves ordinary target sources alone.

            Put the complete interpreter path and any arguments in `allowed_launchers`. For example,
            `/usr/bin/env swift` accepts the first line `#!/usr/bin/env swift`. Add the exact launcher used by
            a generated script if it differs. A shebang must start on the first line.
            """,
        kind: .lint,
        requiresFileOnDisk: true
    )

    func validate(file: SwiftLintFile) -> [StyleViolation] {
        guard let path = file.path, !configuration.scriptDirectories.isEmpty else { return [] }
        let parent = path.standardizedFileURL.deletingLastPathComponent().pathComponents
        let isScript = configuration.scriptDirectories.contains { directory in
            !directory.isEmpty && parent.starts(with: directory.url(directoryHint: .isDirectory).pathComponents)
        }
        guard isScript else { return [] }
        let firstLine = file.contents.prefix { !$0.isNewline }
        if firstLine.hasPrefix("#!") {
            let launcher = firstLine.dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            if !launcher.isEmpty, configuration.allowedLaunchers.contains(launcher) {
                return []
            }
        }
        let location = Location(file: path, line: 1, character: 1)
        return [StyleViolation(ruleDescription: Self.description, severity: configuration.severity, location: location)]
    }
}
