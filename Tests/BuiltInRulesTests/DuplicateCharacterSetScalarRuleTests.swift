import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct DuplicateCharacterSetScalarRuleTests {
    @Test
    func usesDecodedUnicodeScalarsAndFoundationOverloads() throws {
        let config = try #require(makeConfig(nil, DuplicateCharacterSetScalarRule.identifier))
        let example = Example(code: #"""
            import Foundation
            let repeated = "a\u{61}😀"
            let _ = CharacterSet(charactersIn: repeated)
            let _ = CharacterSet(charactersIn: "😀\u{1F600}")
            let _ = CharacterSet(charactersIn: "é" + "e\u{301}")
            let _ = CharacterSet(charactersIn: "ée\u{301}")
            struct Local { init(charactersIn: String) {} }
            let _ = Local(charactersIn: "aa")
            """#)
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [3, 4])
    }

    @Test
    func repeatedScalarsDoNotChangeSetMembership() {
        let repeated = CharacterSet(charactersIn: "é😀😀e\u{301}")
        let unique = CharacterSet(charactersIn: "é😀e\u{301}")
        #expect(repeated == unique)
        #expect(repeated.contains("e"))
    }
}
