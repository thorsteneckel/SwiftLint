import Foundation
@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SuspiciousCharacterSetTrimRuleTests {
    @Test
    func checksWordLikeSetsWithAProjectAllowlist() throws {
        let options = ["allowed_character_sets": ["qwerty"]]
        let config = try #require(makeConfig(options, SuspiciousCharacterSetTrimRule.identifier))
        let example = Example(code: """
            import Foundation
            let suffix = CharacterSet(charactersIn: ".json")
            let _ = "json.json".trimmingCharacters(in: suffix)
            let _ = "abc".trimmingCharacters(in: CharacterSet(charactersIn: "hello"))
            let _ = "abc".trimmingCharacters(in: CharacterSet(charactersIn: "qwerty"))
            let _ = "abc".trimmingCharacters(in: CharacterSet(charactersIn: "abcdef"))
            let _ = "abc".trimmingCharacters(in: CharacterSet(charactersIn: "123"))
            let _ = "abc".trimmingCharacters(in: .whitespaces)
            """)
        #expect(violations(example, config: config, requiresFileOnDisk: true).compactMap(\.location.line) == [3, 4])
    }

    @Test
    func trimmingCanRemoveMoreThanAnExactSuffix() {
        let filename = "json.json"
        #expect(filename.trimmingCharacters(in: CharacterSet(charactersIn: ".json")).isEmpty)
        #expect(filename.dropLast(".json".count) == "json")
    }
}
