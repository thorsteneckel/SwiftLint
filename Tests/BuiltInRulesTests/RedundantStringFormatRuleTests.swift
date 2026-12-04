import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantStringFormatRuleTests {
    @Test
    func distinguishesPlainLiteralsFromRealFormatProcessing() throws {
        let config = try #require(makeConfig(["severity": "error"], "redundant_string_format"))
        let source = ##"""
            import Foundation
            let a = String(format: #"Ready 🌲"#)
            let b = Swift.String(format: "Ready", locale: nil, arguments: [])
            let c: String = .init(format: "\u{0}ready", arguments: [])
            let d = String(format: "\u{25}\u{301}")
            let e = String(format: "%1$@", "first")
            let f = String(format: "100%%")
            let text = "Ready"
            let g = String(format: "\(text)")
            let h = String(format: "Ready", locale: Locale.current)
            func values() -> [CVarArg] { [] }
            let i = String(format: "Ready", arguments: values())
            """##
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [2, 3, 4])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func leavesProjectInitializersAlone() throws {
        let config = try #require(makeConfig(nil, "redundant_string_format"))
        let source = #"""
            import Foundation
            extension String {
                init(format: String) { self = "project: " + format }
            }
            let custom = String(format: "hello")
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
