import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct FormatArgumentPositioningRuleTests {
    @Test(arguments: [
        ("consistent", [4, 5]),
        ("numbered", [3, 4, 5]),
        ("sequential", [4, 5, 6, 9]),
    ])
    func checksConfiguredPositioning(style: String, expectedLines: [Int]) throws {
        let config = try #require(makeConfig(["style": style, "severity": "error"], "format_argument_positioning"))
        let source = #"""
            import Foundation
            func show(_ values: [CVarArg]) {
                _ = String(format: "%*.*f %%", arguments: values)
                _ = String(format: "%d %2$d", arguments: values)
                _ = String(format: "%3$*1$.*f", arguments: values)
                _ = String(format: "%3$*1$.*2$f", arguments: values)
                _ = String(format: "%2$d %1$d", arguments: values)
                _ = String(format: "%1$d %1$d", arguments: values)
                _ = String(format: "%% %1$d", arguments: values)
                _ = String(format: "%2$d", arguments: values)
                _ = String(format: "%#@items@", arguments: values)
                _ = String(format: "100%%", arguments: values)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == expectedLines)
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesOtherFormatAPIsAndDynamicStrings() throws {
        let config = try #require(makeConfig(["style": "numbered"], "format_argument_positioning"))
        let source = #"""
            import Foundation
            extension String {
                init(format: String, _ value: Bool) { self = format }
            }
            let custom = String(format: "%d", true)
            func show(_ format: String, _ values: [CVarArg]) {
                _ = String(format: format, arguments: values)
                _ = String(format: NSLocalizedString("summary", comment: ""), arguments: values)
            }
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
