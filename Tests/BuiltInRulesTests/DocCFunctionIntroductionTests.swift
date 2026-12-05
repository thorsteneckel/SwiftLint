@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DocCFunctionIntroductionTests {
    @Test
    func checksOnlyDirectlyAttachedPlainSummaries() {
        let cases: [(String, Int)] = [
            ("/// This function computes a sum.\r\n@MainActor public func sum() {}", 1),
            ("///\n/// This function reads a value.\n///\n/// Details.\nfunc read() {}", 1),
            ("/// This method writes the data.\nfunc write() {}", 0),
            ("func work() {\n/// This function reads a value.\nfunc read() {}\n}", 0),
            ("/// This function returns a value\n/// whereas its counterpart throws.\nfunc read() {}", 0),
            ("/// This function returns a copy instead of a reference.\nfunc read() {}", 0),
            ("/// This function is called by the delegate.\nfunc work() {}", 0),
            ("///     This function returns a copy.\nfunc read() {}", 0),
            ("/// ```swift\n/// This function returns a copy.\n/// ```\nfunc read() {}", 0),
            ("/// This function returns a copy.\n// A separate comment.\nfunc read() {}", 0),
            ("/** A different summary. */\n/// This function returns a copy.\nfunc read() {}", 0),
        ]
        for (contents, expectedCount) in cases {
            let result = DocCRedundantFunctionIntroductionRule().validate(file: SwiftLintFile(contents: contents))
            #expect(result.count == expectedCount, "\(contents)")
        }
    }
}
