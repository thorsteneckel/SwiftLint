import Foundation
import SourceKittenFramework
import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct ConditionalReturnExpressionRuleTests {
    @Test
    func choosesATypeCheckedReturnForm() throws {
        let short = try #require(makeConfig(nil, ConditionalReturnExpressionRule.identifier))
        let long = try #require(makeConfig(["max_ternary_length": 0], ConditionalReturnExpressionRule.identifier))
        let code = Example(code: """
            func f(_ flag: Bool, _ first: () -> Int, _ second: () -> Int) -> Int {
                if flag { return first() } else { return second() }
            }
            """)
        #expect(violations(code, config: short, requiresFileOnDisk: true).map(\.reason) ==
            ["Return this short value choice with a ternary expression"])
        #expect(violations(code, config: long, requiresFileOnDisk: true).map(\.reason) ==
            ["Return this value choice with an if expression"])
    }

    @Test(.enabled(if: !Request.disableSourceKit))
    func checksReturnChoicesThroughSymlinkedSourcePath() throws {
        let source = URL.cwd.appending(path: "ReturnOriginal.swift")
        let alias = URL.cwd.appending(path: "ReturnLink.swift")
        try """
            func pick(_ flag: Bool, _ first: () -> Int, _ second: () -> Int) -> Int {
                if flag { return first() } else { return second() }
            }
            """.write(to: source, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
        for path in [source, alias] {
            let file = try #require(SwiftLintFile(path: path, isTestFile: true))
            let args = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
            let findings = ConditionalReturnExpressionRule().validate(file: file, compilerArguments: args)
            #expect(findings.map(\.reason) == ["Return this short value choice with a ternary expression"])
        }
    }

    @Test
    func leavesNestedChoicesAndConditionsWithBindingsAlone() throws {
        let config = try #require(makeConfig(nil, ConditionalReturnExpressionRule.identifier))
        let code = Example(code: """
            func nested(_ flag: Bool, _ a: Int, _ b: Int) -> Int {
                if flag { return a > 0 ? a : b } else { return b }
            }
            func binding(_ x: Int?, _ b: Int) -> Int {
                if let x { return x } else { return b }
            }
            """)
        #expect(violations(code, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func distinguishesMemberFunctionsFromInferredBuilderWitnesses() throws {
        let config = try #require(makeConfig(nil, ConditionalReturnExpressionRule.identifier))
        let file = Example(code: """
            @resultBuilder enum Build { static func buildBlock(_ x: Int) -> Int { x } }
            protocol Requirement { @Build func pick(_ flag: Bool, _ a: Int, _ b: Int) -> Int }
            struct Witness {
                func pick(_ flag: Bool, _ a: Int, _ b: Int) -> Int { if flag { return a } else { return b } }
            }
            extension Witness: Requirement {}
            struct Plain {
                func pick(_ flag: Bool, _ a: Int, _ b: Int) -> Int { if flag { return a } else { return b } }
            }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [8])
    }
}
