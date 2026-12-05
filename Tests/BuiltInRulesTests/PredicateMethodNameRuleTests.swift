import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct PredicateMethodNameRuleTests {
    @Test
    func distinguishesQueriesFromActionsAndChecksTheProposedDeclaration() throws {
        let config = try #require(makeConfig(nil, PredicateMethodNameRule.identifier))
        let file = Example(code: """
            typealias Flag = Swift.Bool
            public struct Store {
                let ready = true
                func getCanRetry(for attempts: Int) -> Flag { return attempts < 3 }
                public func getIsValid() -> Bool { 1 == 1 }
                func contains(_ value: Int) -> Bool { value > 0 }
                func getIsReady() -> Bool { ready }
                func getIsBusy() -> Bool { true }
                func isBusy() -> Bool { false }
                func getIsSaved() -> Bool { !save() }
                func save() -> Bool { true }
                func getIsActive() -> Bool? { true }
            }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [4, 5])
        #expect(findings.first?.reason.contains("canRetry(for:)") == true)
        #expect(findings.last?.reason.contains("Review the public predicate") == true)
    }

    @Test
    func appliesConfiguredNamesWithTheirOriginalLabels() throws {
        let names = ["Store.check(for:)": "canRetry"]
        let config = try #require(makeConfig(["method_names": names], PredicateMethodNameRule.identifier))
        let file = Example(code: """
            struct Store {
                func check(for attempts: Int) -> Bool { attempts < 3 }
                func check(with attempts: Int) -> Bool { attempts < 3 }
            }
            struct Other { func check(for attempts: Int) -> Bool { attempts < 3 } }
            """)
        let findings = violations(file, config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line) == [2])
        #expect(findings.first?.reason.contains("canRetry(for:)") == true)
    }

    @Test(.temporaryDirectory)
    func respectsProtocolWitnessesInAnotherFile() throws {
        let model = URL.cwd.appending(path: "Store.swift")
        let other = URL.cwd.appending(path: "Conformance.swift")
        try """
            struct Store {
                func getIsReady() -> Bool { true }
                func getIsEnabled() -> Bool { true }
            }
            """.write(to: model, atomically: true, encoding: .utf8)
        try """
            protocol Reader { func getIsReady() -> Bool }
            extension Store: Reader {}
            """.write(to: other, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: model))
        let arguments = [model.filepath, other.filepath, "-module-name", "Fixture", "-sdk", sdkPath()]
        let findings = CurrentRule.$identifier.withValue(PredicateMethodNameRule.identifier) {
            PredicateMethodNameRule().validate(file: file, compilerArguments: arguments)
        }
        #expect(findings.compactMap(\.location.line) == [3])
    }
}
