import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct HardcodedPasswordArgumentRuleTests {
    @Test(arguments: [
        #"Foundation.URLCredential.init(user: user, password: "fixture-value", persistence: .none)"#,
        ##"FoundationNetworking.URLCredential(user: user, password: #"fixture-value"#, persistence: .none)"##,
        """
        import FoundationNetworking
        let credential = URLCredential(user: user, password: "fixture-value", persistence: p)
        """,
        #"Service.login(user: user, password: "fixture-value")"#,
        #"enum Service { static func login(password: String = "fixture-value") {} }"#,
    ])
    func reportsOnlyTheLocationOfTheLiteral(source: String) throws {
        let rule = try HardcodedPasswordArgumentRule(configuration: ["additional_calls": ["Service.login"]])
        let result = rule.validate(file: SwiftLintFile(contents: source))
        #expect(result.count == 1)
        #expect(result.first?.reason.contains("fixture-value") == false)
    }

    @Test(arguments: [
        #"Other.login(password: "sample")"#,
        #"Service.login(password: loadedValue)"#,
        #"Service.login(password: "prefix-\(token)")"#,
        #"Service.login(password: "")"#,
        #"Service.login(password: "<placeholder>")"#,
        #"Foundation.URLCredential(password: "sample")"#,
        #"class Foundation {}; let c = Foundation.URLCredential(user: u, password: "sample", persistence: p)"#,
        #"func read(URLCredential: CredentialFactory) { URLCredential(user: u, password: "sample", persistence: p) }"#,
        #"enum Other { static func login(password: String = "sample") {} }"#,
    ])
    func ignoresUnconfiguredAndDynamicInputs(source: String) throws {
        let rule = try HardcodedPasswordArgumentRule(configuration: [
            "additional_calls": ["Service.login"],
            "allowed_placeholders": ["<placeholder>"],
        ])
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test(.temporaryDirectory)
    func followsOnlyImmutableLocalAliasesAtCredentialCalls() throws {
        let rule = try HardcodedPasswordArgumentRule(configuration: ["allowed_placeholders": ["<fixture>"]])
        let source = #"""
            import Foundation
            #if canImport(FoundationNetworking)
            import FoundationNetworking
            #endif
            func inspect(_ input: String, _ flag: Bool) {
                let fixed = "synthetic fixture"
                let alias = fixed
                let placeholder = "<fixture>"
                let empty = ""
                var mutable = fixed
                if flag { mutable = input }
                _ = URLCredential(user: "fixture", password: alias, persistence: .none)
                _ = URLCredential(user: "fixture", password: placeholder, persistence: .none)
                _ = URLCredential(user: "fixture", password: empty, persistence: .none)
                _ = URLCredential(user: "fixture", password: mutable, persistence: .none)
                if flag {
                    let fixed = input
                    _ = URLCredential(user: "fixture", password: fixed, persistence: .none)
                }
            }
            """#
        let path = URL.cwd.appending(path: "Example.swift")
        try source.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path))
        let findings = rule.validate(file: file)
        #expect(findings.compactMap(\.location.line) == [12])
        #expect(findings.compactMap(\.location.character) == [50])
        #expect(findings.first?.reason.contains("synthetic fixture") == false)
    }

    @Test(.temporaryDirectory)
    func excludesOnlyTheConfiguredDirectoryComponent() throws {
        let rule = try HardcodedPasswordArgumentRule(configuration: ["excluded_directories": ["Fixtures"]])
        let source = #"Foundation.URLCredential(user: user, password: "sample", persistence: .none)"#
        for (directory, expectedCount) in [("Fixtures", 0), ("FixturesApp", 1)] {
            let folder = URL.cwd.appending(path: directory, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let path = folder.appending(path: "Example.swift")
            try source.write(to: path, atomically: true, encoding: .utf8)
            let file = try #require(SwiftLintFile(path: path))
            #expect(rule.validate(file: file).count == expectedCount)
        }
    }
}
