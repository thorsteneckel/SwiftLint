import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct BlankLineAfterFileDirectiveRuleTests {
    @Test
    func generatedHarnessRunsFileBackedLintRules() throws {
        let config = try #require(makeConfig(nil, BlankLineAfterFileDirectiveRule.identifier))
        let example = Example(code: "#!/usr/bin/env swift\nprint(1)")
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [2])
        let conditional = "#if canImport(Foundation)\nimport Foundation\n#endif\nstruct Service {}"
        #expect(violations(Example(code: conditional), config: config, requiresFileOnDisk: true).isEmpty)
        let script = Example(code: "#!/usr/bin/env swift\n" + conditional)
        #expect(violations(script, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [2])
    }

    @Test(.temporaryDirectory, arguments: [
        ("Package.swift", "// swift-tools-version: 6.0"),
        ("Package@swift-5.9.swift", "//swift-tools-version:5.9; generated manifest"),
        ("Package.swift", "// swift-tools-version:4.2"),
        ("Package.swift", "  //  SWIFT-TOOLS-VERSION: 5.4.0"),
        ("tool.swift", "#!/usr/bin/env swift"),
        ("tool", "#!/usr/bin/swift"),
    ])
    func reportsOnlyMissingSeparation(_ name: String, _ directive: String) throws {
        for lineBreak in ["\n", "\r\n"] {
            let rule = try BlankLineAfterFileDirectiveRule(configuration: ["severity": "error"])
            let findings = try lint(directive + lineBreak + "import Foundation", path: name, rule: rule)
            #expect(findings.map(\.location.line) == [2])
            #expect(findings.map(\.location.character) == [1])
            #expect(findings.allSatisfy { $0.severity == .error })
            #expect(try lint(directive + lineBreak + " \t" + lineBreak + "import Foundation", path: name).isEmpty)
        }
    }

    @Test(.temporaryDirectory, arguments: [
        ("Feature.swift", "// swift-tools-version: 6.0\nstruct S {}"),
        ("Package.swift", "// swift-tools-version: 4.2\nimport PackageDescription"),
        ("Package.swift", "// swift-tools-version: 5.x\nimport PackageDescription"),
        ("Package.swift", "// swift-tools-version: 5.9 \nimport PackageDescription"),
        ("Package.swift", "// swift-tools-version: 6.0\n// Explanation\nimport PackageDescription"),
        ("Package.swift", "#!/usr/bin/swift\nimport PackageDescription"),
        ("tool.swift", "// Swift script\n#!/usr/bin/swift\nprint(1)"),
        ("tool.swift", "#!/usr/bin/env swift-format\nprint(1)"),
        ("tool.sh", "#!/usr/bin/env swift\nprint(1)"),
        ("tool.swift", "#!/usr/bin/swift"),
        ("tool.swift", "\u{FEFF}#!/usr/bin/swift\nprint(1)"),
        ("tool.swift", "#if DEBUG\nimport Foundation\n#endif\nstruct S {}"),
    ])
    func ignoresUnrelatedPrologsAndDirectiveComments(_ name: String, _ source: String) throws {
        #expect(try lint(source, path: name).isEmpty)
    }

    private func lint(
        _ source: String, path: String, rule: BlankLineAfterFileDirectiveRule = .init()
    ) throws -> [StyleViolation] {
        let url = URL.cwd.appending(path: path, directoryHint: .notDirectory)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try rule.validate(file: #require(SwiftLintFile(path: url, isTestFile: true)))
    }
}
