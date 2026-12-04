import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantJoinedStringMapRuleTests {
    @Test
    func checksIdentityFormsAndReceiverTypes() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_joined_string_map"))
        let source = #"""
            typealias Word = String
            func show(_ words: [Word], _ slice: ArraySlice<String>, _ packed: ContiguousArray<String>, _ sep: String) {
                _ = words.map { Swift.String($0) }.joined(separator: sep)
                _ = slice.map { word in return String(describing: word) }.joined()
                _ = words.map(String.init(describing:)).joined(separator: sep)
                _ = packed.map(\.description).joined()
                _ = words.map({ (item: String) in item.description }).joined()
                _ = words.map { $0.debugDescription }.joined()
                _ = words.map { String(describing: $0.count) }.joined()
                _ = words.map { _ in String(describing: sep) }.joined()
                _ = words.map { [copy = sep] in _ = copy; return String($0) }.joined()
                _ = words.map { (item: String?) in String(describing: item) }.joined()
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [3, 4, 5, 6, 7])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesCustomConversionsJoinsAndSinglePassSequences() throws {
        let config = try #require(makeConfig(nil, "redundant_joined_string_map"))
        let source = #"""
            extension String {
                init(_ word: String) { self = word.uppercased() }
                init(describing word: String) { self = word.uppercased() }
            }
            extension ArraySlice where Element == String {
                func joined(separator: String) -> String { "project" }
            }
            func selectType() -> String.Type { print("lookup"); return String.self }
            func check(_ words: [String], _ slice: ArraySlice<String>, _ stream: AnySequence<String>) {
                _ = words.map { String($0) }.joined(separator: ".")
                _ = words.map(String.init(describing:)).joined()
                _ = slice.map { $0.description }.joined(separator: ".")
                _ = stream.map { $0.description }.joined(separator: ".")
                _ = words.map(selectType().init(describing:)).joined()
                _ = words.map { selectType().init(describing: $0) }.joined()
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
