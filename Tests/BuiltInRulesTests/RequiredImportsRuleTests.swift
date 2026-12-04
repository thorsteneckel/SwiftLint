@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RequiredImportsRuleTests {
    @Test
    func reportsMissingModulesOnceInLexicalOrder() throws {
        let rule = try RequiredImportsRule(configuration: ["modules": ["Zed", "Alpha", "Zed", "Present"]])
        let source = "@_exported import Present.Tools\nprotocol API {}"
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.reason == "Missing required imports: Alpha, Zed (configured)")
    }

    @Test
    func configuredNameEndingInPeriodDoesNotCrash() throws {
        let rule = try RequiredImportsRule(configuration: ["modules": ["Example."]])
        let result = rule.validate(file: SwiftLintFile(contents: "struct Example {}"))
        #expect(result.first?.reason == "Missing required imports: Example. (configured)")
    }

    @Test
    func acceptsImportsInNestedConditionalBranches() throws {
        let rule = try RequiredImportsRule(configuration: ["modules": ["TestSupport"]])
        let source = """
            #if DEBUG
            #if canImport(TestSupport)
            @testable import TestSupport
            #endif
            #endif
            """
        #expect(rule.validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func ignoresCommentsAndStringsThatMentionImports() throws {
        let rule = try RequiredImportsRule(configuration: ["modules": ["XCTest"]])
        let file = SwiftLintFile(contents: "// import XCTest\nlet source = \"import XCTest\"")
        #expect(rule.validate(file: file).count == 1)
    }
}
