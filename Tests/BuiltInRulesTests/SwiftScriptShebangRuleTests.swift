import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SwiftScriptShebangRuleTests {
    @Test(.temporaryDirectory, arguments: [
        "#!/usr/bin/env swift\nprint(1)",
        "#!/usr/bin/swift\r\nprint(1)",
        "#! /usr/bin/env swift\t",
    ])
    func acceptsApprovedLaunchers(_ source: String) throws {
        let file = try script(source, at: "Scripts/Sub/tool.swift")
        let rule = try SwiftScriptShebangRule(configuration: ["script_directories": ["Scripts"]])
        #expect(rule.validate(file: file).isEmpty)
    }

    @Test(.temporaryDirectory, arguments: [
        "#!/bin/sh",
        "#!/usr/bin/env swift-tool",
        "#!/usr/bin/env swift --unexpected",
        "\n#!/usr/bin/env swift",
        "print(1)",
        "",
        "#!  ",
    ])
    func reportsMissingOrDifferentLaunchers(_ source: String) throws {
        let file = try script(source, at: "Scripts/tool.swift")
        let rule = try SwiftScriptShebangRule(configuration: ["script_directories": ["Scripts"], "severity": "error"])
        let findings = rule.validate(file: file)
        #expect(findings.count == 1)
        #expect(findings.first?.location == Location(file: file.path, line: 1, character: 1))
        #expect(findings.first?.severity == .error)
    }

    @Test(.temporaryDirectory)
    func honorsCustomLaunchersAndDirectoryBoundaries() throws {
        let launcher = "/opt/tools/swift-runner --script"
        let rule = try SwiftScriptShebangRule(configuration: [
            "script_directories": [URL.cwd.appending(path: "Scripts").path],
            "allowed_launchers": [launcher],
        ])
        #expect(try rule.validate(file: script("#!" + launcher, at: "Scripts/tool.swift")).isEmpty)
        #expect(try rule.validate(file: script("print(1)", at: "ScriptsBackup/tool.swift")).isEmpty)
        #expect(try rule.validate(file: script("print(1)", at: "Sources/App.swift")).isEmpty)
        #expect(try SwiftScriptShebangRule().validate(file: script("print(1)", at: "Scripts/tool.swift")).isEmpty)
    }

    private func script(_ source: String, at path: String) throws -> SwiftLintFile {
        let url = URL.cwd.appending(path: path, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try source.write(to: url, atomically: true, encoding: .utf8)
        return try #require(SwiftLintFile(path: url, isTestFile: true))
    }
}
