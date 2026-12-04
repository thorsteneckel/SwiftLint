import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct ShuffledFirstRuleTests {
    @Test
    func checksArrayBindingsAndSkipsUnknownReceivers() throws {
        let config = try #require(makeConfig(nil, "shuffled_first"))
        let source = """
            func pick(_ numbers: Swift.Array<Int>, stream: some Sequence<Int>) {
                let inferred = [1, 2, 3]
                let custom: CustomList = [1, 2, 3]
                _ = inferred.shuffled().first
                _ = numbers.shuffled().first
                _ = custom.shuffled().first
                _ = stream.shuffled().first
                _ = inferred.shuffled(using: &generator).first
                _ = inferred.shuffled().first { $0 > 0 }
            }
            """
        #expect(violations(Example(code: source), config: config).compactMap(\.location.line).sorted() == [4, 5])
    }
}
