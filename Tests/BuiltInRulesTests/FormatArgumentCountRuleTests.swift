import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FormatArgumentCountRuleTests {
    @Test
    func countsNumberedPositionsAndDynamicFields() throws {
        let config = try #require(makeConfig(["severity": "error"], "format_argument_count"))
        let source = #"""
            import Foundation
            let a = String(format: "%2$d %1$d", 1, 2)
            let b = String(format: "%3$*1$.*2$f", locale: Locale.current, arguments: [5, 2, 1.0])
            let c = String(format: "%1$d %1$d", 1, 2)
            let d = String(format: "%*.*f", arguments: [5, 2])
            let e: String = .init(format: "%%", locale: nil, arguments: [1])
            let f = String(format: "%2$d", 1)
            let g = String(format: "%02.2f %% %lld", 2.0, Int64(3))
            let h = String(format: "\u{25}d", arguments: [])
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 7, 9])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func skipsUnresolvedCountsAndProjectOverloads() throws {
        let config = try #require(makeConfig(nil, "format_argument_count"))
        let source = #"""
            import Foundation
            func format(_ values: [CVarArg], literal: String) {
                _ = String(format: "%*", arguments: [])
                _ = String(format: "%2$d %d", arguments: [])
                _ = String(format: "%0$d", arguments: [])
                _ = String(format: "%999999999999999999999999$d", arguments: [])
                _ = String(format: "%{public}d", arguments: [])
                _ = String(format: "%#@items@", arguments: [])
                _ = String(format: "%d", arguments: values)
                _ = String(format: "\(literal)", arguments: [])
                _ = String(format: literal, arguments: [])
            }
            extension String {
                init(format: String, _ value: Bool) { self = format }
            }
            let custom = String(format: "%d %d", true)
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
