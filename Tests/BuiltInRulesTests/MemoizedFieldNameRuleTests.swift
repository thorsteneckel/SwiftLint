import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MemoizedFieldNameRuleTests {
    @Test
    func requiresAnExplicitPrivateCacheAndOneConsumer() throws {
        let config = try #require(makeConfig(["fields": ["Store.slot"]], MemoizedFieldNameRule.identifier))
        let source = """
            func load() -> Int { 42 }
            final class Store {
                private var slot: Int?
                func image() -> Int {
                    if let cached = self.slot { return cached }
                    let fresh = load()
                    self.slot = fresh
                    return fresh
                }
            }
            """
        let changes = [
            (source, [3]),
            (source.replacingOccurrences(of: "private var slot: Int?", with: "private lazy var slot: Int? = nil"), []),
            (source.replacingOccurrences(of: "private var", with: "var"), []),
            (source.replacingOccurrences(of: "return fresh", with: "return 1"), []),
            (source.replacingOccurrences(of: "func image()", with: "let cachedImage = 4\n    func image()"), []),
            (source + "\nextension Store { func reset() { slot = nil } }", []),
            (source + "\nextension Store { func fallback() -> Int { slot ?? 0 } }", []),
        ]
        for (code, expected) in changes {
            let findings = violations(Example(code: code), config: config, requiresFileOnDisk: true)
            #expect(findings.compactMap(\.location.line) == expected)
        }
        let inactive = try #require(makeConfig(nil, MemoizedFieldNameRule.identifier))
        #expect(violations(Example(code: source), config: inactive, requiresFileOnDisk: true).isEmpty)
    }
}
