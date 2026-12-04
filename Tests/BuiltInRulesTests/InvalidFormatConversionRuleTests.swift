import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct InvalidFormatConversionRuleTests {
    @Test
    func checksDecodedFormatsIndependentlyOfArgumentCount() throws {
        let config = try #require(makeConfig(["severity": "error"], "invalid_format_conversion"))
        let source = #"""
            import Foundation
            func show(_ values: [CVarArg], _ format: String) {
                _ = String(format: "%%Q %*.*f", arguments: values)
                _ = String(format: "\u{25}Q", arguments: values)
                _ = String(format: "%2$*1$llK", locale: Locale.current, arguments: values)
                let _: String = .init(format: "%lld %V", arguments: values)
                _ = String(format: "%#@count@", arguments: values)
                _ = String(format: "%P %n", arguments: values)
                _ = String(format: "value \(format)", arguments: values)
                _ = String(format: format, arguments: values)
                _ = String(format: "%P %?", arguments: values)
            }
            """#
        let results = violations(Example(code: source), config: config, requiresFileOnDisk: true)
        #expect(results.compactMap(\.location.line).sorted() == [4, 5, 6, 11])
        #expect(results.allSatisfy { $0.severity == .error })
    }

    @Test
    func keepsOtherFormatLanguages() throws {
        let config = try #require(makeConfig(nil, "invalid_format_conversion"))
        let source = #"""
            import Foundation
            extension String {
                init(format: String, _ date: Date) { self = format }
            }
            let date = String(format: "%Y", Date())
            #if canImport(ObjectiveC)
            let predicate = NSPredicate(format: "%K == %@", "name", "fixture")
            #endif
            """#
        #expect(violations(Example(code: source), config: config, requiresFileOnDisk: true).isEmpty)
    }
}
