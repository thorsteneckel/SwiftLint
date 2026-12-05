@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DoCatchStatementCountRuleTests {
    @Test
    func countsWrittenThrowingOperationsInTheProtectedScope() throws {
        let rule = try DoCatchStatementCountRule(configuration: ["warning": 1, "error": 2, "only_throwing": true])
        let source = """
            do {
                func later() throws { try load() }
                let callback = { try load() }
                try? recover()
                try! recover()
                let result = try load()
                if result.isEmpty { throw Empty() }
                try save(result)
            } catch { try rethrowError() }
            """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.severity == .error)
        #expect(violations.first?.reason.contains("3 statements") == true)
    }

    @Test
    func checksNestedHandlersIndependentlyAndCountsConditionalAlternativesConservatively() throws {
        let rule = try DoCatchStatementCountRule(configuration: ["warning": 1])
        let source = """
            do {
                #if DEBUG
                prepare(); configure()
                #endif
                do { try load(); try save() } catch { ignore(error) }
            } catch { report(error) }
            """
        let violations = rule.validate(file: SwiftLintFile(contents: source))
        #expect(violations.count == 1)
        #expect(violations.first?.location.line == 5)
    }
}
