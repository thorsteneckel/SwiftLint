import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct MalformedFormatSpecifierRuleTests {
    @Test
    func checksNumericBoundsAndIncompleteDirectives() throws {
        let config = try #require(makeConfig(["severity": "error"], "malformed_format_specifier"))
        let source = #"""
            import Foundation
            func show(_ values: [CVarArg]) {
                _ = String(format: "%127$d %1$d", arguments: values)
                _ = String(format: "%128$d", arguments: values)
                _ = String(format: "%0$d", arguments: values)
                _ = String(format: "%2$*128$d", arguments: values)
                _ = String(format: "%1$.*99999999999999999999999$f", arguments: values)
                _ = String(format: "%2147483647.2147483647f", arguments: values)
                _ = String(format: "%2147483648f", arguments: values)
                _ = String(format: "\u{25}.", arguments: values)
                _ = String(format: "%% %01$d", arguments: values)
                _ = String(format: "%3$*1$.*2$f", arguments: values)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 7, 9, 10])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func preservesDynamicFormatsLocalizationAndOverloads() throws {
        let config = try #require(makeConfig(nil, "malformed_format_specifier"))
        let source = #"""
            import Foundation
            func show(_ format: String, _ values: [CVarArg]) {
                _ = String(format: format, arguments: values)
                _ = String(format: "\(format)%", arguments: values)
                _ = String(format: "%#@items@", arguments: values)
                _ = String(format: "%Q", arguments: values)
            }
            extension String {
                init(format: String, _ value: Bool) { self = format }
            }
            let custom = String(format: "100%", true)
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
