import SwiftLintCore
import TestHelpers
import Testing

@testable import SwiftLintBuiltInRules

@Suite(.rulesRegistered)
struct PlainStringConcatenationRuleTests {
    @Test
    func distinguishesPlainTextOutputFromEscapingStrings() throws {
        let config = try #require(makeConfig(nil, PlainStringConcatenationRule.identifier))
        let file = Example(code: """
            func logLine(_ name: String, _ count: Int) {
                let text = "item " + name + " " + String(count)
                Swift.print(text)
            }
            func passthrough(_ name: String) -> String { "item " + name }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [2])
    }

    @Test
    func rejectsCustomStringInterpolation() throws {
        let config = try #require(makeConfig(nil, PlainStringConcatenationRule.identifier))
        let file = Example(code: """
            extension DefaultStringInterpolation {
                mutating func appendInterpolation(_ text: String) { appendLiteral("masked") }
            }
            func f(_ value: String) { Swift.print("item " + value) }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }

    @Test
    func rejectsCustomAdditionEvenWhenBothOperandsAreStrings() throws {
        let config = try #require(makeConfig(nil, PlainStringConcatenationRule.identifier))
        let file = Example(code: """
            extension String {
                static func + (_ lhs: String, _ rhs: String) -> String { "custom" }
            }
            func f(_ value: String) { Swift.print("item " + value) }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).isEmpty)
    }

    #if canImport(SwiftUI)
    @Test
    func distinguishesVerbatimSwiftUITextFromLocalization() throws {
        let config = try #require(makeConfig(nil, PlainStringConcatenationRule.identifier))
        let file = Example(code: """
            import SwiftUI
            func plain(_ name: String) -> Text { Text(verbatim: "item " + name) }
            func label(_ name: String) -> Text { Text("item " + name) }
            """)
        #expect(violations(file, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [2])
    }
    #endif
}
