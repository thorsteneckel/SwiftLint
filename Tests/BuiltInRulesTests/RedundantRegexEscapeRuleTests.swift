@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct RedundantRegexEscapeRuleTests {
    @Test
    func reportsTheEscapePositionsWithUnicodeBeforeTheLiteral() throws {
        let line = #"let title = "🐈"; let regex = ##/[a\.]\!$/##"#
        let rule = try RedundantRegexEscapeRule(configuration: ["severity": "error"])
        let findings = rule.validate(file: SwiftLintFile(contents: "// header\r\n" + line))
        let offsets = line.utf16.enumerated().compactMap { $0.element == 92 ? $0.offset + 1 : nil }
        #expect(findings.map(\.location.line) == [2, 2])
        #expect(findings.compactMap(\.location.character) == offsets)
        #expect(findings.allSatisfy { $0.severity == .error })
    }

    @Test(arguments: [
        #"let re = #/[a-z]\!/#"#,
        #"let re = #/[a&&b]\!/#"#,
        #"let re = #/(?x)a\!/#"#,
        #"let re = #/\Q\!\E/#"#,
        #"let re = #/\d\!/#"#,
        #"let re = #/a\\,b/#"#,
        #"let re = #/a\/b/#"#,
        #"let re = #/a\+b/#"#,
        ##"let re = #/a\#b/#"##,
    ])
    func leavesMeaningfulEscapesAndOtherSyntaxAlone(source: String) {
        #expect(RedundantRegexEscapeRule().validate(file: SwiftLintFile(contents: source)).isEmpty)
    }

    @Test
    func punctuationAndBackslashRunsPreserveNativeMatches() throws {
        let samples = ["a,b", "a\\,b", "a.b", "a|b", "a\u{301}b", "abb", "a\nb"]
        for (escaped, plain) in [(#"a\,b"#, "a,b"), (#"a[\.|,]b"#, "a[.|,]b"), (#"a\\\,b"#, #"a\\,b"#)] {
            let before = try Regex<AnyRegexOutput>(escaped)
            let after = try Regex<AnyRegexOutput>(plain)
            for input in samples {
                #expect(input.firstMatch(of: before)?.range == input.firstMatch(of: after)?.range)
            }
        }
    }
}
