@testable import SwiftLintBuiltInRules
import SwiftLintCore
import TestHelpers
import Testing

@Suite(.rulesRegistered)
struct SingleIterationLoopRuleTests {
    @Test
    func respectsTransferTargetsAndScope() throws {
        let config = try #require(makeConfig(nil, SingleIterationLoopRule.identifier))
        let file = Example(code: """
            func f(_ input: [Int], ready: Bool) {
                for n in input where n > 0 { print(n); break }
                for n in input { switch n { case 1: return; default: return } }
                for n in input { switch n { case 1: break; default: return } }
                for n in input { if n > 0 { continue }; return }
                repeat { if ready { return } else { break } } while ready
                outer: for n in input { if n == 0 { break outer }; return }
                for n in input { defer { print(n) }; break }
            }
            """)
        let findings = violations(file, config: config)
        #expect(findings.compactMap(\.location.line) == [2, 3, 6])
    }
}
