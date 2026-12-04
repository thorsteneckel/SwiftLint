import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct EmptyCollectionFactoryRuleTests {
    @Test
    func resolvesFactoriesWithBindingsLabelsAndTrailingClosureSyntax() throws {
        let config = try #require(makeConfig(["severity": "error"], "empty_collection_factory"))
        let code = """
            typealias Names = [String?]
            func take(_ factory: () -> Names) { _ = factory() }
            func make(factory: () -> [Int: Names]) { _ = factory() }
            let a: () -> Names = { [] }
            let d: () -> [Int: Names] = { return [:] }
            func test() {
                take({ [] })
                take { [] }
                make(factory: { [:] })
                make { [:] }
            }
            """
        let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
        #expect(findings.compactMap(\.location.line).sorted() == [4, 5, 7, 8, 9, 10])
        #expect(findings.allSatisfy { $0.severity == .error })
        #expect(findings.contains { $0.reason.contains("Dictionary.init") })
    }

    @Test
    func skipsBuilderCallsCustomLiteralsAndClosuresWithWork() throws {
        let config = try #require(makeConfig(nil, "empty_collection_factory"))
        let code = """
            @resultBuilder enum Builder {
                static func buildExpression(_ input: [Int]) -> [Int] { input }
                static func buildBlock(_ input: [Int]) -> [Int] { [42] + input }
            }
            func transformed(@Builder _ make: () -> [Int]) { print(make()) }
            func run() {
                transformed { [] }
                let s: () -> Set<Int> = { [] }
                let n: () -> [Int] = { [1] }
                let d: () -> [String: Int] = { ["x": 1] }
                let effects: () -> [Int] = { print("called"); return [] }
                let c: () -> [Int] = { /* empty on purpose */ [] }
                _ = (s, n, d, effects, c)
            }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func skipsAContextWithAShadowingInitializer() throws {
        let config = try #require(makeConfig(nil, "empty_collection_factory"))
        let code = """
            enum Dictionary {}
            let values: () -> [Int: Bool] = { [:] }
            """
        #expect(violations(Example(code: code), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
