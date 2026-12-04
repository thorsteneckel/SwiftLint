import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct UnlabeledBooleanArgumentRuleTests {
    @Test
    func checksTheSelectedDeclarationAndConfiguredNames() throws {
        let config = try #require(makeConfig(["allowed_functions": ["special"], "severity": "error"],
                                             "unlabeled_boolean_argument"))
        let source = """
            typealias Flag = Bool
            struct Panel {
                func update(_ name: String, _ animated: Flag) {}
                func update(_ name: String, animated: Flag) {}
            }
            func special(_ flag: Bool) {}
            func setEnabled(_ value: Bool) {}
            func showAnimated(_ animated: Bool) {}
            func check(_ panel: Panel, _ name: String, _ animated: Bool) {
                panel.update(name, true)
                panel.update(name, animated: false)
                panel.update(name, animated)
                setEnabled(false)
                showAnimated(true)
                special(true)
                func redraw(_ dirty: Bool, times: Int = 1) {}
                redraw(false)
            }
            """
        let findings = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [10, 17])
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    #if os(macOS)
        @Test(.enabled(if: !Request.disableSourceKit), .temporaryDirectory, .sourceKitRequestsWithoutRule)
        func checksOnlyCompilerInputsThroughDirectoryAliases() throws {
            let directory = URL.cwd.appendingPathComponent("real", isDirectory: true)
            let alias = URL.cwd.appendingPathComponent("alias", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: directory)
            let library = directory.appendingPathComponent("Library.swift")
            let client = directory.appendingPathComponent("Client.swift")
            try "func render(_ flag: Bool) {}\n".write(to: library, atomically: true, encoding: .utf8)
            try "func show() { render(true) }\n".write(to: client, atomically: true, encoding: .utf8)
            let aliasClient = alias.appendingPathComponent("Client.swift")
            let aliasLibrary = alias.appendingPathComponent("Library.swift")
            let file = try #require(SwiftLintFile(path: aliasClient, isTestFile: true))
            let rule = UnlabeledBooleanArgumentRule()
            let common = ["-module-name", "Fixture", "-sdk", sdkPath()]
            let included = common + [aliasClient.filepath, aliasLibrary.filepath]
            #expect(rule.validate(file: file, compilerArguments: included).compactMap(\.location.line) == [1])
            let excluded = common + [aliasClient.filepath]
            #expect(rule.validate(file: file, compilerArguments: excluded).isEmpty)
        }
    #endif

    @Test
    func preservesProtocolAndOverrideSignaturesAndNonBooleanParameters() throws {
        let config = try #require(makeConfig(nil, "unlabeled_boolean_argument"))
        let source = """
            protocol P { func run(_ value: Bool) }
            class Base { func show(_ mode: Bool) {} }
            final class Concrete: Base, P {
                func run(_ value: Bool) {}
                override func show(_ mode: Bool) {}
            }
            struct Choice: ExpressibleByBooleanLiteral { init(booleanLiteral value: Bool) {} }
            func own(_ mode: Choice) {}
            func optional(_ mode: Bool?) {}
            func generic<T>(_ value: T) {}
            func check(_ api: Concrete, _ contract: any P) {
                api.show(true)
                api.run(false)
                contract.run(true)
                own(true)
                optional(false)
                generic(true)
                print(false)
            }
            """
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
