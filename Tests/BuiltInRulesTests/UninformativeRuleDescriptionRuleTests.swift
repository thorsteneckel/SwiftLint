import Foundation
import SourceKittenFramework
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered, .temporaryDirectory, .sourceKitRequestsWithoutRule)
struct UninformativeRuleDescriptionRuleTests {
    @Test(.enabled(if: !Request.disableSourceKit))
    func identifiesTheRuleMetadataConstructorBeforeCheckingItsText() throws {
        let path = URL.cwd.appending(path: "Metadata.swift")
        let code = """
            struct RuleDescription {
                init(identifier: String, name: String, description: String) {}
            }
            let a = RuleDescription(identifier: "read_file", name: "Read File", description: "READ file!")
            let b = RuleDescription(identifier: "read_file", name: "Read File", description: "TODO")
            let c = RuleDescription(identifier: "read_file", name: "Read File", description: "Lies die ganze Datei")
            let d = RuleDescription(identifier: "read_file", name: "Read File", description: "")
            let e = RuleDescription(identifier: "read_file", name: "Other", description: "read_file")
            """
        try code.write(to: path, atomically: true, encoding: .utf8)
        let file = try #require(SwiftLintFile(path: path, isTestFile: true))
        let rule = UninformativeRuleDescriptionRule()
        let core = ["-module-name", "SwiftLintCore", "-sdk", sdkPath(), path.filepath]
        let lines = rule.validate(file: file, compilerArguments: core).compactMap(\.location.line)
        #expect(lines == [4, 5, 7, 8])
        let limited = try UninformativeRuleDescriptionRule(configuration: ["maximum_summary_words": 3])
        #expect(limited.validate(file: file, compilerArguments: core).compactMap(\.location.line) == [4, 5, 6, 7, 8])
        let other = ["-module-name", "App", "-sdk", sdkPath(), path.filepath]
        #expect(rule.validate(file: file, compilerArguments: other).isEmpty)
    }
}
